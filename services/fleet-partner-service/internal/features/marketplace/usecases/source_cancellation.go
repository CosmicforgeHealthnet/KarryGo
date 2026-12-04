package usecases

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
)

// sourceStandDownActor is the system actor recorded when the source request
// dies underneath a corporate assignment.
const sourceStandDownActor = "event-ingestion"

// standDownAssignment converges the request's live corporate assignment with
// a source request that was cancelled or expired (Section 66 ASN-012).
//
// Without it the offer closed but the assignment stayed PENDING (still
// showing the provider Accept and Decline on work that no longer exists) or
// ACCEPTED (with execution queued against a dead request). The assignment is
// cancelled, its provider and asset holds released, and
// organization.assignment.cancelled.v1 names the provider so the owning
// execution service can tell them.
//
// Work already in canonical execution is deliberately not touched here: an
// EXECUTION_START_PENDING or READY_FOR_EXECUTION assignment converges through
// the execution-start outcome and the source trip events instead.
func (s *Service) standDownAssignment(ctx context.Context, tx pgx.Tx,
	projection *models.RequestProjection, reasonCode string) error {
	assignment, err := s.opts.Assignments.LockLiveForProjection(ctx, tx,
		projection.OrganizationID, projection.ID)
	if errors.Is(err, repositories.ErrNotFound) {
		return nil
	}
	if err != nil {
		return err
	}
	if !models.CanTransition(assignment.Status, models.AssignmentCancelled) {
		return nil
	}
	reason := reasonCode
	if err := s.opts.Assignments.Transition(ctx, tx, assignment, models.AssignmentCancelled,
		assignment.Version, models.StateHistoryEntry{
			ActorType: "SYSTEM", ActorID: sourceStandDownActor, ReasonCode: &reason,
		}); err != nil {
		return err
	}
	if err := s.opts.Assignments.ReleaseReservations(ctx, tx, assignment.ID); err != nil {
		return err
	}
	if err := s.opts.Audit.Record(ctx, tx, audit.Entry{
		OrganizationID: assignment.OrganizationID,
		ActorType:      "system", ActorID: sourceStandDownActor,
		Action: "assignment.cancelled", ResourceType: "assignment", ResourceID: assignment.ID,
		PreviousValues: map[string]any{"status": assignment.Status},
		NewValues:      map[string]any{"status": models.AssignmentCancelled},
		Reason:         reasonCode,
	}); err != nil {
		return err
	}
	return s.opts.Events.Publish(ctx, tx, "organization.assignment.cancelled.v1", "assignment",
		assignment.ID, assignment.Version+1, assignment.OrganizationID, "",
		map[string]any{
			"assignmentId":        assignment.ID,
			"requestProjectionId": assignment.RequestProjectionID,
			"membershipId":        assignment.MembershipID,
			"executingProviderId": assignment.ExecutingProviderID,
			"sourceService":       assignment.SourceService,
			"previousStatus":      assignment.Status,
			"reason":              reasonCode,
			"sourceCancelled":     true,
		})
}
