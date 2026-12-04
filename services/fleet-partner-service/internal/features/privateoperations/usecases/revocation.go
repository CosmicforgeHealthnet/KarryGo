package usecases

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// CancelForRevocationTx withdraws the open private assignments of a provider
// or vehicle whose platform verification was revoked (Section 66 COMP-002),
// inside the caller's transaction. A pending offer is cancelled; accepted or
// execution-ready work also schedules the source execution cancellation, so
// the owning execution service stops the trip rather than a local status
// write pretending it stopped. Every cancelled assignment announces that it
// needs reassignment; nothing is reassigned automatically. Assignments
// already resolved are left alone, so a replayed revocation changes nothing.
func (s *Service) CancelForRevocationTx(ctx context.Context, tx pgx.Tx, org string, assignmentIDs []string, reason string) (int, error) {
	if reason == "" {
		reason = "VERIFICATION_REVOKED"
	}
	t := tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypeSystem, ActorID: "verification-revocation", CorrelationID: reason}
	cancelled := 0
	for _, id := range assignmentIDs {
		a, err := s.opts.Repository.LockAssignment(ctx, tx, org, id)
		if err != nil {
			return cancelled, err
		}
		if a.Status != models.StatusPending && a.Status != models.StatusAccepted && a.Status != models.StatusReady {
			continue
		}
		executing := a.Status == models.StatusAccepted || a.Status == models.StatusReady
		if executing {
			if err = s.opts.Repository.RequestExecutionCancellation(ctx, tx, org, id); err != nil && !errors.Is(err, repositories.ErrConflict) {
				return cancelled, err
			}
		}
		updated, err := s.opts.Repository.SetAssignmentStatus(ctx, tx, org, id, a.Version, models.StatusCancelled, reason, "", "")
		if err != nil {
			return cancelled, err
		}
		if err = s.opts.Repository.History(ctx, tx, org, id, a.Status, models.StatusCancelled, reason, string(t.ActorType), t.ActorID, t.CorrelationID); err != nil {
			return cancelled, err
		}
		if err = s.stopDecided(ctx, tx, a, "CANCELLED"); err != nil {
			return cancelled, err
		}
		if err = s.opts.Audit.Record(ctx, tx, audit.EntryFromTenant(t, "private_assignments.cancelled", "private_assignment", id)); err != nil {
			return cancelled, err
		}
		if s.opts.Events != nil {
			if err = s.opts.Events.Publish(ctx, tx, "private_assignment.cancelled.v1", "private_assignment", id, updated.Version, org, t.CorrelationID,
				map[string]any{"assignmentId": id, "reasonCode": reason, "executionCancellationRequested": executing}); err != nil {
				return cancelled, err
			}
			if err = s.opts.Events.Publish(ctx, tx, "private_assignment.reassignment_required.v1", "private_assignment", id, updated.Version, org, t.CorrelationID,
				map[string]any{"assignmentId": id, "automaticProviderSelection": false, "reasonCode": reason}); err != nil {
				return cancelled, err
			}
		}
		cancelled++
	}
	return cancelled, nil
}
