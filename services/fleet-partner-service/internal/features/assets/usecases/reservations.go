package usecases

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/approvalgate"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// RetirementOperationType names the approval policy governing retirement.
const RetirementOperationType = "ASSET_RETIREMENT"

// SetApprovals binds the approval framework used by retirement.
func (s *Service) SetApprovals(p approvalgate.Port) { s.o.Approvals = p }

func systemTenant(org string) tenant.Context {
	return tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypeSystem, ActorID: "asset-lifecycle-worker"}
}

// Reserve holds an asset for one purpose over [from, to) (Section 58.7).
// Reservations never overlap each other or a planned or active provider
// assignment. A window that has already started moves the asset to RESERVED
// at once; a future window is SCHEDULED and activated by the sweep.
func (s *Service) Reserve(ctx context.Context, t tenant.Context, assetID string, in models.ReserveInput) (models.Reservation, error) {
	if e := s.gate(s.o.Flags.Assignments, true); e != nil {
		return models.Reservation{}, e
	}
	in.Purpose = strings.TrimSpace(in.Purpose)
	now := s.o.Now().UTC()
	if in.Purpose == "" || in.From.IsZero() || in.To.IsZero() {
		return models.Reservation{}, apperrors.BadRequest("from, to and purpose are required.", nil)
	}
	if !in.To.After(in.From) || !in.To.After(now) {
		return models.Reservation{}, apperrors.BadRequest("to must be after from and in the future.", nil)
	}
	if in.To.Sub(in.From) > models.MaxReservationWindow {
		return models.Reservation{}, apperrors.BadRequest("A reservation may last at most 30 days.", nil)
	}
	if in.From.Before(now) {
		in.From = now
	}
	if _, e := s.GetAsset(ctx, t, assetID); e != nil {
		return models.Reservation{}, e
	}
	out := models.Reservation{ID: ids.New("asr"), OrganizationID: t.OrganizationID, AssetID: assetID, ReservedFrom: in.From.UTC(), ReservedTo: in.To.UTC(), Purpose: in.Purpose, Status: models.ReservationScheduled, CreatedBy: t.ActorID}
	startsNow := !in.From.After(now)
	e := s.tx(ctx, func(tx pgx.Tx) error {
		lock, x := s.repo.LockAsset(ctx, tx, t.OrganizationID, assetID)
		if x != nil {
			return x
		}
		if lock.LifecycleStatus != models.LifecycleActive {
			return apperrors.Conflict("A retired or archived asset cannot be reserved.", nil)
		}
		switch lock.OperationalStatus {
		case models.OpBlocked, models.OpUnderMaintenance, models.OpOutOfService:
			return apperrors.Conflict("The asset is held for safety or maintenance and cannot be reserved.", nil)
		case models.OpDraft, models.OpPendingVerification:
			return apperrors.Conflict("The asset has not been verified and cannot be reserved.", nil)
		}
		if startsNow && lock.OperationalStatus != models.OpAvailable {
			return apperrors.Conflict("The asset is not available for an immediate reservation.", nil)
		}
		taken, x := s.repo.ReservationWindowTaken(ctx, tx, t.OrganizationID, assetID, out.ReservedFrom, out.ReservedTo)
		if x != nil {
			return x
		}
		if taken {
			return apperrors.Conflict("The asset is already reserved or assigned in that window.", nil)
		}
		if startsNow {
			out.Status = models.ReservationActive
		}
		if x = s.repo.InsertReservation(ctx, tx, &out); x != nil {
			return x
		}
		version := lock.Version
		if startsNow {
			if version, x = s.repo.SetOperationalStatus(ctx, tx, t.OrganizationID, assetID, lock.OperationalStatus, models.OpReserved); x != nil {
				return x
			}
			if x = s.assetHistory(ctx, tx, t, assetID, lock.OperationalStatus, models.OpReserved, lock.LifecycleStatus, "RESERVE", version, map[string]any{"reservationId": out.ID}); x != nil {
				return x
			}
		}
		return s.record(ctx, tx, t, "asset.reserved.v1", "asset", assetID, version, map[string]any{"assetId": assetID, "reservation": out})
	})
	return out, e
}

// runReservations activates reservations whose window started and expires
// those whose window ended, returning a RESERVED asset to AVAILABLE.
func (s *Service) runReservations(ctx context.Context, org string) error {
	due, e := s.repo.DueReservations(ctx, org, s.o.Now().UTC())
	if e != nil {
		return e
	}
	t := systemTenant(org)
	now := s.o.Now().UTC()
	for _, r := range due {
		r := r
		e := s.tx(ctx, func(tx pgx.Tx) error {
			lock, x := s.repo.LockAsset(ctx, tx, org, r.AssetID)
			if x != nil {
				return x
			}
			if !r.ReservedTo.After(now) {
				if _, x = s.repo.SetReservationStatus(ctx, tx, org, r.ID, r.Status, models.ReservationExpired); x != nil {
					return x
				}
				version := lock.Version
				if r.Status == models.ReservationActive && lock.OperationalStatus == models.OpReserved && lock.LifecycleStatus == models.LifecycleActive {
					if version, x = s.repo.SetOperationalStatus(ctx, tx, org, r.AssetID, models.OpReserved, models.OpAvailable); x != nil {
						return x
					}
					if x = s.assetHistory(ctx, tx, t, r.AssetID, models.OpReserved, models.OpAvailable, lock.LifecycleStatus, "RESERVATION_EXPIRED", version, map[string]any{"reservationId": r.ID}); x != nil {
						return x
					}
				}
				return s.record(ctx, tx, t, "asset.reservation_expired.v1", "asset", r.AssetID, version, map[string]any{"assetId": r.AssetID, "reservationId": r.ID})
			}
			// The window has started: hold the asset only once it is free.
			if lock.LifecycleStatus != models.LifecycleActive || lock.OperationalStatus != models.OpAvailable {
				return nil
			}
			if _, x = s.repo.SetReservationStatus(ctx, tx, org, r.ID, models.ReservationScheduled, models.ReservationActive); x != nil {
				return x
			}
			version, x := s.repo.SetOperationalStatus(ctx, tx, org, r.AssetID, models.OpAvailable, models.OpReserved)
			if x != nil {
				return x
			}
			if x = s.assetHistory(ctx, tx, t, r.AssetID, models.OpAvailable, models.OpReserved, lock.LifecycleStatus, "RESERVATION_STARTED", version, map[string]any{"reservationId": r.ID}); x != nil {
				return x
			}
			return s.record(ctx, tx, t, "asset.reserved.v1", "asset", r.AssetID, version, map[string]any{"assetId": r.AssetID, "reservationId": r.ID})
		})
		if e != nil {
			return fmt.Errorf("asset reservation %s: %w", r.ID, e)
		}
	}
	return nil
}

// runInspectionDue moves AVAILABLE assets with overdue preventive
// maintenance to INSPECTION_DUE and returns them to AVAILABLE once nothing
// is overdue (Section 58.7).
func (s *Service) runInspectionDue(ctx context.Context, org string) error {
	due, cleared, e := s.repo.InspectionDueTransitions(ctx, org)
	if e != nil {
		return e
	}
	t := systemTenant(org)
	move := func(assetID, from, to, reason, event string) error {
		return s.tx(ctx, func(tx pgx.Tx) error {
			lock, x := s.repo.LockAsset(ctx, tx, org, assetID)
			if x != nil {
				return x
			}
			if lock.OperationalStatus != from || lock.LifecycleStatus != models.LifecycleActive {
				return nil
			}
			version, x := s.repo.SetOperationalStatus(ctx, tx, org, assetID, from, to)
			if x != nil {
				return x
			}
			if x = s.assetHistory(ctx, tx, t, assetID, from, to, lock.LifecycleStatus, reason, version, map[string]any{"assetId": assetID}); x != nil {
				return x
			}
			return s.record(ctx, tx, t, event, "asset", assetID, version, map[string]any{"assetId": assetID, "operationalStatus": to})
		})
	}
	for _, id := range due {
		if e := move(id, models.OpAvailable, models.OpInspectionDue, "INSPECTION_DUE", "asset.inspection_due.v1"); e != nil {
			return e
		}
	}
	for _, id := range cleared {
		if e := move(id, models.OpInspectionDue, models.OpAvailable, "INSPECTION_CLEARED", "asset.available.v1"); e != nil {
			return e
		}
	}
	return nil
}

// RetireAsset retires an asset once the ASSET_RETIREMENT approval is decided
// (Section 58.7). Without approvalRequestId it raises the approval request
// and returns it; with one, it requires that exact approval, then retires.
func (s *Service) RetireAsset(ctx context.Context, t tenant.Context, id string, expected int64, approvalRequestID string) (models.RetireResult, error) {
	asset, e := s.GetAsset(ctx, t, id)
	if e != nil {
		return models.RetireResult{}, e
	}
	if expected <= 0 {
		return models.RetireResult{}, apperrors.BadRequest("expectedVersion is required.", nil)
	}
	if !models.CanTransitionLifecycle(asset.LifecycleStatus, models.LifecycleRetired) {
		return models.RetireResult{}, apperrors.Conflict("This asset cannot be retired.", nil)
	}
	if s.o.Approvals == nil {
		return models.RetireResult{}, errorcodes.Conflict(errorcodes.ApprovalRequired, "Asset retirement requires approval, and no approval framework is configured.")
	}
	payload := map[string]any{"assetId": id, "action": "RETIRE"}
	if strings.TrimSpace(approvalRequestID) == "" {
		requestID, e := s.o.Approvals.Request(ctx, approvalgate.RequestInput{
			OrganizationID: t.OrganizationID, OrganizationUserID: t.OrganizationUserID, BranchID: asset.BranchID,
			ResourceType: "asset", ResourceID: id, Action: "RETIRE", OperationType: RetirementOperationType,
			Payload: payload, ExpectedSubjectVersion: expected,
			IdempotencyKey: "asset-retire:" + id + ":" + fmt.Sprint(expected), CorrelationID: t.CorrelationID,
		})
		if e != nil {
			return models.RetireResult{}, e
		}
		return models.RetireResult{Asset: asset, ApprovalRequestID: requestID, ApprovalStatus: "PENDING"}, nil
	}
	if e := s.o.Approvals.RequireApproved(ctx, t.OrganizationID, approvalRequestID, payload); e != nil {
		return models.RetireResult{}, e
	}
	retired, e := s.updateLifecycle(ctx, t, id, expected, "RETIRE", approvalRequestID)
	if e != nil {
		return models.RetireResult{}, e
	}
	return models.RetireResult{Asset: retired, ApprovalRequestID: approvalRequestID, ApprovalStatus: "APPROVED"}, nil
}

// activeReservationConsumed marks the asset's ACTIVE reservation CONSUMED
// when it is assigned; a missing reservation is not an error.
func (s *Service) consumeReservation(ctx context.Context, tx pgx.Tx, org, assetID string) error {
	r, e := s.repo.ActiveReservation(ctx, tx, org, assetID)
	if errors.Is(e, pgx.ErrNoRows) {
		return nil
	}
	if e != nil {
		return e
	}
	_, e = s.repo.SetReservationStatus(ctx, tx, org, r.ID, models.ReservationActive, models.ReservationConsumed)
	return e
}
