package usecases

import (
	"context"
	"errors"
	"net/http"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
)

// AcceptancePreconditionFailed is the stable code a provider receives when
// the response-time eligibility recheck definitively refuses an acceptance
// (Section 63 catalogue: assignment_acceptance_precondition_failed, 409).
const AcceptancePreconditionFailed apperrors.Code = "assignment_acceptance_precondition_failed"

// lostEligibilityActor names the system actor that resolves an assignment
// whose provider or asset stopped being eligible before acceptance.
const lostEligibilityActor = "acceptance-eligibility-recheck"

// definitiveIneligibility reports whether a response-time eligibility error
// is a decided refusal rather than an answer nobody could give.
//
// Only a decided refusal resolves the assignment. An authority that could not
// be reached (eligibility unknown or stale, 503) leaves the assignment pending
// so the provider can simply try again; cancelling work because a dependency
// blinked would punish the provider for an outage.
func definitiveIneligibility(err error) bool {
	appErr := apperrors.From(err)
	if appErr.Code == errorcodes.EligibilityBlocked {
		return true
	}
	// recheckEligibility reports a decided ineligibility as 409; its
	// "could not confirm" outcome is 503.
	return appErr.Status == http.StatusConflict
}

// resolveLostEligibility resolves an assignment whose provider or asset is
// no longer eligible at the moment the provider tries to accept it
// (Section 66 ASN-009).
//
// The acceptance is refused with a stable precondition error. The assignment
// is not left PENDING_PROVIDER_RESPONSE until its deadline: it is cancelled,
// its provider and asset holds are released and a reassignment case
// (trigger ELIGIBILITY_LOST) hands the work back to a dispatcher, all in one
// transaction. Nothing here is a penalty on the provider.
func (s *Service) resolveLostEligibility(ctx context.Context, input AcceptAssignmentInput, cause error) error {
	causeCode := string(apperrors.From(cause).Code)
	refusal := errorcodes.Conflict(AcceptancePreconditionFailed,
		"You can no longer accept this assignment because it is no longer eligible. "+
			"It has been returned to your dispatcher.")

	err := database.WithinTx(ctx, s.opts.Pool, func(tx pgx.Tx) error {
		assignment, err := s.lockOwnedAssignment(ctx, tx, input.AssignmentID, input.Actor)
		if err != nil {
			return err
		}
		// Someone else resolved it in the meantime (expiry, decline,
		// cancellation): nothing is left to hand back.
		if assignment.Status != models.AssignmentPendingProviderResponse {
			return nil
		}
		reason := causeCode
		if err := s.opts.Assignments.Transition(ctx, tx, assignment, models.AssignmentCancelled,
			assignment.Version, models.StateHistoryEntry{
				ActorType: "SYSTEM", ActorID: lostEligibilityActor, ReasonCode: &reason,
				RequestID: input.RequestID, CorrelationID: input.CorrelationID,
				Metadata: map[string]any{"trigger": models.TriggerEligibilityLost},
			}); err != nil {
			return mapTransitionError(err)
		}
		if err := s.opts.Assignments.ReleaseReservations(ctx, tx, assignment.ID); err != nil {
			return err
		}
		if err := s.opts.Assignments.CreateReassignmentCase(ctx, tx, assignment.OrganizationID,
			&models.ReassignmentCase{
				RequestProjectionID:   assignment.RequestProjectionID,
				OriginAssignmentID:    assignment.ID,
				Trigger:               models.TriggerEligibilityLost,
				ReasonCode:            &reason,
				ExcludedMembershipIDs: []string{assignment.MembershipID},
			}); err != nil {
			return err
		}
		// The organization still holds the request; only the provider changes.
		if projection, err := s.opts.Projections.LockByID(ctx, tx, assignment.OrganizationID,
			assignment.RequestProjectionID); err == nil &&
			projection.ProjectionStatus == models.ProjectionAssignmentPending {
			if err := s.opts.Projections.SetStatus(ctx, tx, assignment.OrganizationID, projection.ID,
				models.ProjectionOrganizationAccepted, projection.Version); err != nil {
				return err
			}
		}
		if err := s.opts.Audit.Record(ctx, tx, audit.Entry{
			OrganizationID: assignment.OrganizationID,
			ActorType:      "system", ActorID: lostEligibilityActor,
			Action: "assignment.eligibility_lost", ResourceType: "assignment", ResourceID: assignment.ID,
			NewValues: map[string]any{"status": models.AssignmentCancelled, "reasonCode": causeCode},
			Reason:    causeCode,
			RequestID: input.RequestID, CorrelationID: input.CorrelationID,
			NetworkMeta: input.Actor.responseNetworkMeta(),
		}); err != nil {
			return err
		}
		if err := s.opts.Events.Publish(ctx, tx, "organization.assignment.cancelled.v1", "assignment",
			assignment.ID, assignment.Version+1, assignment.OrganizationID, input.CorrelationID,
			map[string]any{
				"assignmentId":        assignment.ID,
				"membershipId":        assignment.MembershipID,
				"executingProviderId": assignment.ExecutingProviderID,
				"reason":              models.TriggerEligibilityLost,
				"reasonCode":          causeCode,
			}); err != nil {
			return err
		}
		return s.opts.Events.Publish(ctx, tx, "organization.assignment.reassignment_required.v1",
			"assignment", assignment.ID, assignment.Version+1, assignment.OrganizationID,
			input.CorrelationID, map[string]any{
				"assignmentId":        assignment.ID,
				"requestProjectionId": assignment.RequestProjectionID,
				"trigger":             models.TriggerEligibilityLost,
				"requiresHumanReview": false,
			})
	})
	if err != nil {
		var appErr *apperrors.Error
		if errors.As(err, &appErr) && appErr.Code == errorcodes.ExpectedVersionMismatch {
			// Lost a race with another resolution; the refusal still stands.
			return refusal
		}
		return err
	}
	s.opts.Metrics.IncCounter("fleet_partner_assignment_eligibility_lost_total",
		map[string]string{"reason": causeCode}, 1)
	return refusal
}

// replayAfterConflict resolves a concurrent duplicate of the SAME provider
// decision (Section 66 ASN-005).
//
// findReplay runs before the response transaction, so two concurrent
// deliveries of one decision can both miss it: one commits, the other waits
// on the assignment row lock and then sees the assignment already resolved.
// That second delivery is not a conflicting decision, it is the same one, so
// it must receive the same result as an exact replay. Only when the recorded
// response really carries this clientResponseId (and the same decision) is
// the conflict turned into a replay; anything else keeps the conflict.
func (s *Service) replayAfterConflict(ctx context.Context, cause error, membershipID string,
	clientResponseID string, assignmentID string, decision, reason, note string,
	evidence []string) (*AssignmentResult, error) {
	if clientResponseID == "" || apperrors.From(cause).Status != http.StatusConflict {
		return nil, nil
	}
	return s.findReplay(ctx, membershipID, clientResponseID, assignmentID, decision, reason, note, evidence)
}

// respondVersion is the version a provider decision advances: the caller's
// expectedVersion when given (already checked against the locked row), else
// the locked row's own version.
func respondVersion(assignment *models.Assignment, expected int64) int64 {
	if expected != 0 {
		return expected
	}
	return assignment.Version
}
