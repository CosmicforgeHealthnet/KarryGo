package repositories

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// Spec 57.5 (X1) work-order part reservations. Every balance write is a
// single guarded UPDATE of the (location, part) row, so concurrent callers
// serialize on that row lock and re-check the guard: free stock can never be
// reserved twice and reserved stock never exceeds on hand.

const partReservationCols = `r.id,r.organization_id,r.work_order_id,r.part_id,r.inventory_location_id,l.code,
r.quantity_reserved::float8,r.quantity_issued::float8,r.quantity_released::float8,r.status,r.created_by,r.version,r.created_at,r.updated_at`

func scanPartReservation(row pgx.Row) (models.PartReservation, error) {
	var v models.PartReservation
	e := row.Scan(&v.ID, &v.OrganizationID, &v.WorkOrderID, &v.PartID, &v.InventoryLocationID, &v.LocationCode,
		&v.QuantityReserved, &v.QuantityIssued, &v.QuantityReleased, &v.Status, &v.CreatedBy, &v.Version, &v.CreatedAt, &v.UpdatedAt)
	v.QuantityOutstanding = v.QuantityReserved - v.QuantityIssued - v.QuantityReleased
	return v, e
}

// EnsureInventoryLocation returns the id of the (branch, code) inventory
// location, creating it on first use (the same rule ApplyLocationBalance
// uses).
func (r *Repository) EnsureInventoryLocation(ctx context.Context, q database.Querier, org, branchID, locationReference string) (string, error) {
	var id string
	e := r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_inventory_locations(id,organization_id,branch_id,code,name)
		VALUES($1,$2,$3,$4,$4) ON CONFLICT(organization_id,branch_id,code) DO UPDATE SET code=EXCLUDED.code RETURNING id`,
		ids.New("ilc"), org, branchID, InventoryLocationCode(locationReference)).Scan(&id)
	return id, e
}

// ReserveBalance adds qty to the balance's reserved quantity only while the
// free stock (on hand - reserved) covers it.
func (r *Repository) ReserveBalance(ctx context.Context, q database.Querier, org, locationID, partID string, qty float64) error {
	var reserved float64
	e := r.q(q).QueryRow(ctx, `UPDATE fleet_partner_inventory_balances SET quantity_reserved=quantity_reserved+$3,
		version=version+1, updated_at=now()
		WHERE inventory_location_id=$1 AND part_id=$2 AND quantity_on_hand-quantity_reserved >= $3 AND organization_id=$4
		RETURNING quantity_reserved::float8`, locationID, partID, qty, org).Scan(&reserved)
	if errors.Is(e, pgx.ErrNoRows) {
		return models.ErrInsufficientFreeStock
	}
	return e
}

// ReleaseBalance returns qty of reserved stock to free stock.
func (r *Repository) ReleaseBalance(ctx context.Context, q database.Querier, org, locationID, partID string, qty float64) error {
	tag, e := r.q(q).Exec(ctx, `UPDATE fleet_partner_inventory_balances SET quantity_reserved=quantity_reserved-$3,
		version=version+1, updated_at=now()
		WHERE inventory_location_id=$1 AND part_id=$2 AND quantity_reserved >= $3 AND organization_id=$4`, locationID, partID, qty, org)
	if e == nil && tag.RowsAffected() == 0 {
		return errors.New("assets: reserved balance is smaller than the reservation released")
	}
	return e
}

// ConsumeReservedBalance moves qty of reserved stock out of the location:
// on hand and reserved both fall by qty.
func (r *Repository) ConsumeReservedBalance(ctx context.Context, q database.Querier, org, locationID, partID string, qty float64) error {
	tag, e := r.q(q).Exec(ctx, `UPDATE fleet_partner_inventory_balances SET quantity_on_hand=quantity_on_hand-$3,
		quantity_reserved=quantity_reserved-$3, version=version+1, updated_at=now()
		WHERE inventory_location_id=$1 AND part_id=$2 AND quantity_reserved >= $3 AND quantity_on_hand >= $3 AND organization_id=$4`, locationID, partID, qty, org)
	if e == nil && tag.RowsAffected() == 0 {
		return errors.New("assets: reserved balance is smaller than the quantity issued")
	}
	return e
}

// InsertPartReservation records a new reservation.
func (r *Repository) InsertPartReservation(ctx context.Context, q database.Querier, v *models.PartReservation) error {
	return r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_work_order_part_reservations
		(id,organization_id,work_order_id,part_id,inventory_location_id,quantity_reserved,created_by)
		VALUES($1,$2,$3,$4,$5,$6,$7) RETURNING status,version,created_at,updated_at`,
		v.ID, v.OrganizationID, v.WorkOrderID, v.PartID, v.InventoryLocationID, v.QuantityReserved, v.CreatedBy).
		Scan(&v.Status, &v.Version, &v.CreatedAt, &v.UpdatedAt)
}

// LockPartReservation locks one reservation of the work order.
func (r *Repository) LockPartReservation(ctx context.Context, q database.Querier, org, workOrderID, id string) (models.PartReservation, error) {
	return scanPartReservation(r.q(q).QueryRow(ctx, `SELECT `+partReservationCols+`
		FROM fleet_partner_work_order_part_reservations r JOIN fleet_partner_inventory_locations l ON l.id=r.inventory_location_id
		WHERE r.organization_id=$1 AND r.work_order_id=$2 AND r.id=$3 FOR UPDATE OF r`, org, workOrderID, id))
}

// UpdatePartReservationQuantities writes the new issued/released totals and
// the status they imply, guarded by the expected version.
func (r *Repository) UpdatePartReservationQuantities(ctx context.Context, q database.Querier, org, id string, expected int64, issued, released float64, status string) (int64, error) {
	var version int64
	e := r.q(q).QueryRow(ctx, `UPDATE fleet_partner_work_order_part_reservations SET quantity_issued=$4, quantity_released=$5,
		status=$6, version=version+1, updated_at=now()
		WHERE organization_id=$1 AND id=$2 AND version=$3 RETURNING version`, org, id, expected, issued, released, status).Scan(&version)
	return version, e
}

// ListPartReservations lists a work order's reservations, oldest first.
// lock=true locks the live ones (used when a work order completes or is
// cancelled and releases what is left).
func (r *Repository) ListPartReservations(ctx context.Context, q database.Querier, org, workOrderID string, liveOnly, lock bool) ([]models.PartReservation, error) {
	sql := `SELECT ` + partReservationCols + `
		FROM fleet_partner_work_order_part_reservations r JOIN fleet_partner_inventory_locations l ON l.id=r.inventory_location_id
		WHERE r.organization_id=$1 AND r.work_order_id=$2 AND (NOT $3 OR r.status IN('RESERVED','PARTIALLY_ISSUED'))
		ORDER BY r.created_at, r.id`
	if lock {
		sql += ` FOR UPDATE OF r`
	}
	rows, e := r.q(q).Query(ctx, sql, org, workOrderID, liveOnly)
	if e != nil {
		return nil, e
	}
	return collect(rows, scanPartReservation)
}
