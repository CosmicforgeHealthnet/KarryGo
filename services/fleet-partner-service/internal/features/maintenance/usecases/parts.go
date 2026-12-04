package usecases

import (
	"context"

	"github.com/jackc/pgx/v5"

	assetmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// Spec 57.5 (X1): parts reserved for, issued to and released from a work
// order. The work order is locked first in every command, then the asset
// feature's stock primitives run in the same transaction.

// partsReservable are the work-order states that may hold new reservations:
// approved work that has not finished.
func partsReservable(status string) bool {
	switch status {
	case "APPROVED", "SCHEDULED", "IN_PROGRESS", "WAITING_PARTS":
		return true
	}
	return false
}

// partsIssuable are the states in which reserved parts are consumed.
func partsIssuable(status string) bool {
	switch status {
	case "IN_PROGRESS", "WAITING_PARTS", "QUALITY_CHECK":
		return true
	}
	return false
}

func (s *Service) lockOpenWorkOrder(ctx context.Context, tx pgx.Tx, t tenant.Context, workOrderID string) (string, error) {
	status, x := s.repo.LockWorkOrderStatus(ctx, tx, t.OrganizationID, workOrderID)
	if x != nil {
		return "", apperrors.NotFound("Resource not found.", x)
	}
	return status, nil
}

// ReserveWorkOrderPart reserves free stock of a part for an approved,
// unfinished work order. Concurrent reservations of the last units serialize
// on the balance row: exactly as many succeed as free stock covers; the rest
// get inventory_insufficient (backorder).
func (s *Service) ReserveWorkOrderPart(ctx context.Context, t tenant.Context, workOrderID string, in assetmodels.ReservePartInput) (assetmodels.PartReservation, error) {
	if e := s.gate(s.o.Flags.Maintenance, true); e != nil {
		return assetmodels.PartReservation{}, e
	}
	if _, e := s.GetWorkOrder(ctx, t, workOrderID); e != nil {
		return assetmodels.PartReservation{}, e
	}
	var out assetmodels.PartReservation
	e := s.tx(ctx, func(tx pgx.Tx) error {
		status, x := s.lockOpenWorkOrder(ctx, tx, t, workOrderID)
		if x != nil {
			return x
		}
		if !partsReservable(status) {
			return errorcodes.Conflict("work_order_parts_not_allowed", "Parts can be reserved only for an approved work order that is not finished.")
		}
		out, x = s.o.Assets.ReservePartTx(ctx, tx, t, workOrderID, in)
		return x
	})
	return out, e
}

// IssueWorkOrderPart consumes reserved parts on a work order in progress.
func (s *Service) IssueWorkOrderPart(ctx context.Context, t tenant.Context, workOrderID, reservationID string, in assetmodels.PartReservationAction) (assetmodels.PartReservation, error) {
	if e := s.gate(s.o.Flags.Maintenance, true); e != nil {
		return assetmodels.PartReservation{}, e
	}
	if _, e := s.GetWorkOrder(ctx, t, workOrderID); e != nil {
		return assetmodels.PartReservation{}, e
	}
	var out assetmodels.PartReservation
	e := s.tx(ctx, func(tx pgx.Tx) error {
		status, x := s.lockOpenWorkOrder(ctx, tx, t, workOrderID)
		if x != nil {
			return x
		}
		if !partsIssuable(status) {
			return errorcodes.Conflict("work_order_parts_not_allowed", "Reserved parts are issued only while the work order is in progress.")
		}
		out, x = s.o.Assets.IssueReservedPartTx(ctx, tx, t, workOrderID, reservationID, in)
		return x
	})
	return out, e
}

// ReleaseWorkOrderPart returns reserved parts to free stock (unreserve).
func (s *Service) ReleaseWorkOrderPart(ctx context.Context, t tenant.Context, workOrderID, reservationID string, in assetmodels.PartReservationAction) (assetmodels.PartReservation, error) {
	if e := s.gate(s.o.Flags.Maintenance, true); e != nil {
		return assetmodels.PartReservation{}, e
	}
	if _, e := s.GetWorkOrder(ctx, t, workOrderID); e != nil {
		return assetmodels.PartReservation{}, e
	}
	var out assetmodels.PartReservation
	e := s.tx(ctx, func(tx pgx.Tx) error {
		if _, x := s.lockOpenWorkOrder(ctx, tx, t, workOrderID); x != nil {
			return x
		}
		var x error
		out, x = s.o.Assets.ReleasePartReservationTx(ctx, tx, t, workOrderID, reservationID, in)
		return x
	})
	return out, e
}

// ListWorkOrderParts lists a visible work order's part reservations.
func (s *Service) ListWorkOrderParts(ctx context.Context, t tenant.Context, workOrderID string) ([]assetmodels.PartReservation, error) {
	if _, e := s.GetWorkOrder(ctx, t, workOrderID); e != nil {
		return nil, e
	}
	return s.o.Assets.ListWorkOrderPartReservations(ctx, t, workOrderID)
}
