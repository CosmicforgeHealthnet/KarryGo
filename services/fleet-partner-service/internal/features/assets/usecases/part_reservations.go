package usecases

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// Spec 57.5 (X1): work-order part reservations over the inventory balances.
// The maintenance feature owns the work-order rules (which states may
// reserve or issue, release on completion/cancellation) and locks the work
// order first; these primitives run inside its transaction and own the
// stock rules. Lock order is always work order -> reservation -> part ->
// balance, so concurrent commands cannot deadlock.

// PartReservationRepository is the persistence of part reservations.
// repositories.Repository satisfies it.
type PartReservationRepository interface {
	EnsureInventoryLocation(ctx context.Context, q database.Querier, org, branchID, locationReference string) (string, error)
	ReserveBalance(ctx context.Context, q database.Querier, org, locationID, partID string, qty float64) error
	ReleaseBalance(ctx context.Context, q database.Querier, org, locationID, partID string, qty float64) error
	ConsumeReservedBalance(ctx context.Context, q database.Querier, org, locationID, partID string, qty float64) error
	InsertPartReservation(ctx context.Context, q database.Querier, v *models.PartReservation) error
	LockPartReservation(ctx context.Context, q database.Querier, org, workOrderID, id string) (models.PartReservation, error)
	UpdatePartReservationQuantities(ctx context.Context, q database.Querier, org, id string, expected int64, issued, released float64, status string) (int64, error)
	ListPartReservations(ctx context.Context, q database.Querier, org, workOrderID string, liveOnly, lock bool) ([]models.PartReservation, error)
}

var errFreeStock = apperrors.New(http.StatusConflict, "inventory_insufficient",
	"Not enough free stock of this part at that location; it is on hand but reserved, or not on hand.", nil)

func (s *Service) partReservations() (PartReservationRepository, error) {
	if r, ok := s.repo.(PartReservationRepository); ok {
		return r, nil
	}
	return nil, apperrors.Unavailable("Part reservations are unavailable.", nil)
}

// ReservePartTx reserves free stock of a part at a location for the work
// order, inside the caller's transaction (the caller holds the work-order
// lock). It refuses when on hand minus already reserved does not cover the
// quantity.
func (s *Service) ReservePartTx(ctx context.Context, tx pgx.Tx, t tenant.Context, workOrderID string, in models.ReservePartInput) (models.PartReservation, error) {
	repo, e := s.partReservations()
	if e != nil {
		return models.PartReservation{}, e
	}
	if e := s.gate(s.o.Flags.Inventory, true); e != nil {
		return models.PartReservation{}, e
	}
	if strings.TrimSpace(in.PartID) == "" || in.Quantity <= 0 {
		return models.PartReservation{}, apperrors.Validation("partId and a positive quantity are required.", nil)
	}
	part, e := s.GetPart(ctx, t, in.PartID)
	if e != nil {
		return models.PartReservation{}, e
	}
	if part.Status != "" && part.Status != "ACTIVE" {
		return models.PartReservation{}, apperrors.Conflict("This part is not active.", nil)
	}
	// Serialize with every other stock writer of this part.
	if _, _, e = s.repo.LockPartStock(ctx, tx, t.OrganizationID, in.PartID); e != nil {
		return models.PartReservation{}, e
	}
	locationID, e := repo.EnsureInventoryLocation(ctx, tx, t.OrganizationID, part.BranchID, in.LocationReference)
	if e != nil {
		return models.PartReservation{}, e
	}
	if e = repo.ReserveBalance(ctx, tx, t.OrganizationID, locationID, in.PartID, in.Quantity); errors.Is(e, models.ErrInsufficientFreeStock) {
		return models.PartReservation{}, errFreeStock
	} else if e != nil {
		return models.PartReservation{}, e
	}
	v := models.PartReservation{ID: ids.New("wpr"), OrganizationID: t.OrganizationID, WorkOrderID: workOrderID, PartID: in.PartID,
		InventoryLocationID: locationID, LocationCode: models.InventoryLocationCode(in.LocationReference), QuantityReserved: in.Quantity, CreatedBy: t.ActorID}
	if e = repo.InsertPartReservation(ctx, tx, &v); e != nil {
		return v, e
	}
	v.QuantityOutstanding = v.QuantityReserved
	return v, s.record(ctx, tx, t, "work_order.part_reserved.v1", "work_order_part_reservation", v.ID, v.Version, v)
}

// IssueReservedPartTx consumes reserved stock for the work order: the
// reservation's outstanding quantity, the balance's reserved and on-hand
// quantities and the part projection all fall by the issued quantity, and an
// ISSUE stock movement against the work order is written.
func (s *Service) IssueReservedPartTx(ctx context.Context, tx pgx.Tx, t tenant.Context, workOrderID, reservationID string, in models.PartReservationAction) (models.PartReservation, error) {
	repo, e := s.partReservations()
	if e != nil {
		return models.PartReservation{}, e
	}
	if e := s.gate(s.o.Flags.Inventory, true); e != nil {
		return models.PartReservation{}, e
	}
	v, e := repo.LockPartReservation(ctx, tx, t.OrganizationID, workOrderID, reservationID)
	if errors.Is(e, pgx.ErrNoRows) {
		return v, apperrors.NotFound("Part reservation not found.", nil)
	} else if e != nil {
		return v, e
	}
	if in.ExpectedVersion > 0 && in.ExpectedVersion != v.Version {
		return v, apperrors.Conflict("Version conflict.", nil)
	}
	if !v.Live() {
		return v, apperrors.Conflict("This reservation has no outstanding quantity.", nil)
	}
	qty := in.Quantity
	if qty == 0 {
		qty = v.QuantityOutstanding
	}
	if qty <= 0 || qty > v.QuantityOutstanding {
		return v, apperrors.Validation("quantity must be positive and at most the outstanding reserved quantity.", nil)
	}
	onHand, reorder, e := s.repo.LockPartStock(ctx, tx, t.OrganizationID, v.PartID)
	if e != nil {
		return v, e
	}
	if e = repo.ConsumeReservedBalance(ctx, tx, t.OrganizationID, v.InventoryLocationID, v.PartID, qty); e != nil {
		return v, e
	}
	projected := onHand - qty
	if projected < 0 {
		return v, apperrors.Conflict("Stock cannot become negative.", nil)
	}
	partVersion, e := s.repo.SetPartProjection(ctx, tx, t.OrganizationID, v.PartID, projected)
	if e != nil {
		return v, e
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		reason = "WORK_ORDER_PART_ISSUED"
	}
	m := models.StockMovement{ID: ids.New("stm"), OrganizationID: t.OrganizationID, PartID: v.PartID, LocationReference: v.LocationCode,
		MovementType: "ISSUE", Reason: reason, WorkOrderID: workOrderID, CorrelationID: "wpr:" + v.ID + ":" + ids.New("iss"),
		CreatedBy: t.ActorID, Quantity: qty}
	if e = s.repo.InsertStockMovement(ctx, tx, &m); e != nil {
		return v, e
	}
	if e = s.record(ctx, tx, t, "stock_movement.recorded.v1", "stock_movement", m.ID, 1, m); e != nil {
		return v, e
	}
	issued := v.QuantityIssued + qty
	status := models.PartReservationStatus(v.QuantityReserved, issued, v.QuantityReleased)
	if v.Version, e = repo.UpdatePartReservationQuantities(ctx, tx, t.OrganizationID, v.ID, v.Version, issued, v.QuantityReleased, status); e != nil {
		return v, e
	}
	v.QuantityIssued, v.Status = issued, status
	v.QuantityOutstanding = v.QuantityReserved - v.QuantityIssued - v.QuantityReleased
	if e = s.record(ctx, tx, t, "work_order.part_issued.v1", "work_order_part_reservation", v.ID, v.Version,
		map[string]any{"reservation": v, "stockMovementId": m.ID, "quantity": qty}); e != nil {
		return v, e
	}
	if onHand > reorder && projected <= reorder {
		if e = s.record(ctx, tx, t, "part.reorder_required.v1", "part", v.PartID, partVersion, map[string]any{"partId": v.PartID, "stockMovementId": m.ID, "projectedQuantity": projected, "reorderLevel": reorder}); e != nil {
			return v, e
		}
	}
	return v, nil
}

// ReleasePartReservationTx returns outstanding reserved stock to free stock
// (quantity 0 releases everything outstanding).
func (s *Service) ReleasePartReservationTx(ctx context.Context, tx pgx.Tx, t tenant.Context, workOrderID, reservationID string, in models.PartReservationAction) (models.PartReservation, error) {
	repo, e := s.partReservations()
	if e != nil {
		return models.PartReservation{}, e
	}
	v, e := repo.LockPartReservation(ctx, tx, t.OrganizationID, workOrderID, reservationID)
	if errors.Is(e, pgx.ErrNoRows) {
		return v, apperrors.NotFound("Part reservation not found.", nil)
	} else if e != nil {
		return v, e
	}
	if in.ExpectedVersion > 0 && in.ExpectedVersion != v.Version {
		return v, apperrors.Conflict("Version conflict.", nil)
	}
	if !v.Live() {
		return v, apperrors.Conflict("This reservation has no outstanding quantity.", nil)
	}
	qty := in.Quantity
	if qty == 0 {
		qty = v.QuantityOutstanding
	}
	if qty <= 0 || qty > v.QuantityOutstanding {
		return v, apperrors.Validation("quantity must be positive and at most the outstanding reserved quantity.", nil)
	}
	return s.releaseReservation(ctx, tx, t, repo, v, qty, strings.TrimSpace(in.Reason))
}

func (s *Service) releaseReservation(ctx context.Context, tx pgx.Tx, t tenant.Context, repo PartReservationRepository, v models.PartReservation, qty float64, reason string) (models.PartReservation, error) {
	if e := repo.ReleaseBalance(ctx, tx, t.OrganizationID, v.InventoryLocationID, v.PartID, qty); e != nil {
		return v, e
	}
	released := v.QuantityReleased + qty
	status := models.PartReservationStatus(v.QuantityReserved, v.QuantityIssued, released)
	version, e := repo.UpdatePartReservationQuantities(ctx, tx, t.OrganizationID, v.ID, v.Version, v.QuantityIssued, released, status)
	if e != nil {
		return v, e
	}
	v.Version, v.QuantityReleased, v.Status = version, released, status
	v.QuantityOutstanding = v.QuantityReserved - v.QuantityIssued - v.QuantityReleased
	return v, s.record(ctx, tx, t, "work_order.part_released.v1", "work_order_part_reservation", v.ID, v.Version,
		map[string]any{"reservation": v, "quantity": qty, "reason": reason})
}

// ReleaseWorkOrderPartsTx releases everything still reserved for the work
// order; it runs when the work order completes or is cancelled. It returns
// how many reservations it released.
func (s *Service) ReleaseWorkOrderPartsTx(ctx context.Context, tx pgx.Tx, t tenant.Context, workOrderID, reason string) (int, error) {
	repo, e := s.partReservations()
	if e != nil {
		return 0, e
	}
	live, e := repo.ListPartReservations(ctx, tx, t.OrganizationID, workOrderID, true, true)
	if e != nil {
		return 0, e
	}
	for _, v := range live {
		if _, e = s.releaseReservation(ctx, tx, t, repo, v, v.QuantityOutstanding, reason); e != nil {
			return 0, e
		}
	}
	return len(live), nil
}

// ListWorkOrderPartReservations lists the work order's reservations.
func (s *Service) ListWorkOrderPartReservations(ctx context.Context, t tenant.Context, workOrderID string) ([]models.PartReservation, error) {
	repo, e := s.partReservations()
	if e != nil {
		return nil, e
	}
	if e := s.gate(s.o.Flags.Inventory, false); e != nil {
		return nil, e
	}
	return repo.ListPartReservations(ctx, nil, t.OrganizationID, workOrderID, false, false)
}
