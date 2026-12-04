package usecases

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
)

// Section 58.3 offer lifecycle commands driven by source facts. Each runs in
// the caller's transaction, moves the offer through the repository's guarded
// SetStatus, and writes audit and an outbox event with it.

// recordOfferChange writes the audit entry and outbox event of one offer move.
func (s *Service) recordOfferChange(ctx context.Context, tx pgx.Tx, offer *models.Offer, to, actorID, reasonCode, event string, extra map[string]any) error {
	if err := s.opts.Audit.Record(ctx, tx, audit.Entry{
		OrganizationID: offer.OrganizationID, ActorType: "SYSTEM", ActorID: actorID,
		Action: "marketplace.offer_" + to, ResourceType: "marketplace_offer", ResourceID: offer.ID,
		PreviousValues: map[string]any{"status": offer.Status}, NewValues: map[string]any{"status": to},
		Reason: reasonCode,
	}); err != nil {
		return err
	}
	if s.opts.Events == nil {
		return nil
	}
	payload := map[string]any{"offerId": offer.ID, "requestProjectionId": offer.RequestProjectionID,
		"previousStatus": offer.Status, "status": to, "reasonCode": reasonCode}
	for k, v := range extra {
		payload[k] = v
	}
	return s.opts.Events.Publish(ctx, tx, event, "offer", offer.ID, offer.Version+1, offer.OrganizationID, "", payload)
}

// confirmReservedOffer moves a RESERVED offer to ACCEPTED once the source
// confirms the reservation (a reservation event naming this organization, a
// created trip, or a confirmed execution start). Nothing happens when the
// offer is not RESERVED.
func (s *Service) confirmReservedOffer(ctx context.Context, tx pgx.Tx, organizationID, projectionID, actorID string) error {
	offer, err := s.opts.Offers.GetLiveByProjection(ctx, tx, organizationID, projectionID)
	if errors.Is(err, repositories.ErrNotFound) {
		return nil
	}
	if err != nil {
		return err
	}
	locked, err := s.opts.Offers.LockByID(ctx, tx, organizationID, offer.ID)
	if err != nil || locked.Status != models.OfferReserved {
		return err
	}
	if err := s.opts.Offers.SetStatus(ctx, tx, organizationID, locked.ID, models.OfferAccepted,
		locked.Version, "SYSTEM", actorID, "source_reservation_confirmed", ""); err != nil {
		return err
	}
	return s.recordOfferChange(ctx, tx, locked, models.OfferAccepted, actorID,
		"source_reservation_confirmed", "organization.offer.accepted.v1", nil)
}

// releaseReservedOffer returns a RESERVED offer to OFFERED when the source
// refuses or releases the reservation: providers who lost the race to the
// refused acceptance see the offer again, and the assignment the refused
// acceptance created (if it has not reached execution) is cancelled.
func (s *Service) releaseReservedOffer(ctx context.Context, tx pgx.Tx, organizationID, projectionID, reasonCode string) error {
	offer, err := s.opts.Offers.GetLiveByProjection(ctx, tx, organizationID, projectionID)
	if errors.Is(err, repositories.ErrNotFound) {
		return nil
	}
	if err != nil {
		return err
	}
	locked, err := s.opts.Offers.LockByID(ctx, tx, organizationID, offer.ID)
	if err != nil || locked.Status != models.OfferReserved {
		return err
	}
	if err := s.opts.Offers.SetStatus(ctx, tx, organizationID, locked.ID, models.OfferOffered,
		locked.Version, "SYSTEM", "event-ingestion", reasonCode, ""); err != nil {
		return err
	}
	reopened, err := s.opts.Offers.ReopenLostRaceRecipients(ctx, tx, locked.ID)
	if err != nil {
		return err
	}
	cancelled, err := s.cancelAssignmentForOffer(ctx, tx, organizationID, locked.ID, reasonCode)
	if err != nil {
		return err
	}
	return s.recordOfferChange(ctx, tx, locked, models.OfferOffered, "event-ingestion", reasonCode,
		"organization_offer.released.v1", map[string]any{"recipientsReopened": reopened, "assignmentCancelled": cancelled})
}

// cancelAssignmentForOffer cancels the not-yet-executing assignment created
// from an offer whose acceptance did not stand. It reports whether one was
// cancelled.
func (s *Service) cancelAssignmentForOffer(ctx context.Context, tx pgx.Tx, organizationID, offerID, reasonCode string) (bool, error) {
	assignment, err := s.opts.Assignments.LockLiveForOffer(ctx, tx, organizationID, offerID)
	if errors.Is(err, repositories.ErrNotFound) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	if !models.CanTransition(assignment.Status, models.AssignmentCancelled) {
		return false, nil
	}
	reason := reasonCode
	if err := s.opts.Assignments.Transition(ctx, tx, assignment, models.AssignmentCancelled,
		assignment.Version, models.StateHistoryEntry{ActorType: "SYSTEM", ActorID: "event-ingestion", ReasonCode: &reason}); err != nil {
		return false, err
	}
	return true, s.opts.Assignments.ReleaseReservations(ctx, tx, assignment.ID)
}
