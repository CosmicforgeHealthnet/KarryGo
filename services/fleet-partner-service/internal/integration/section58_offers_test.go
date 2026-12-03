package integration_test

import (
	"context"
	"testing"
	"time"

	mktmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	mktrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/repositories"
	mktusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
)

func s58OfferStatus(t *testing.T, offers *mktrepos.OfferRepository, org, id string) string {
	t.Helper()
	offer, err := offers.GetByID(context.Background(), org, id)
	if err != nil {
		t.Fatal(err)
	}
	return offer.Status
}

// TestSection58_DelegatedAcceptanceReservesUntilSourceConfirms covers 58.3:
// a provider's delegated acceptance holds the offer RESERVED, the source's
// reservation event makes it ACCEPTED, and the guarded SetStatus refuses a
// move from a state the matrix does not allow.
func TestSection58_DelegatedAcceptanceReservesUntilSourceConfirms(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	service := newOpportunityService(pool, false)
	offers := mktrepos.NewOfferRepository(pool)
	org := createOrganization(t, pool, "S58 Offer Confirm", "RC-S58-OFC")
	projection := seedProjection(t, pool, org.ID, "req-s58-confirm", mktmodels.ProjectionOffered)
	provider := seedProviderMembership(t, pool, org.ID, "drv-s58-confirm")
	offer, recipients := seedOfferWithRecipients(t, pool, org.ID, projection.ID, []*providermodels.Membership{provider}, 5*time.Minute)

	if _, err := service.AcceptOffer(ctx, mktusecases.OfferResponseInput{Actor: dispatchActor(*provider.ProviderID), OfferID: offer.ID,
		ClientResponseID: "client-s58-confirm", ExpectedVersion: recipients[0].Version, DispatchReservationID: "res-s58-confirm"}); err != nil {
		t.Fatal(err)
	}
	if got := s58OfferStatus(t, offers, org.ID, offer.ID); got != mktmodels.OfferReserved {
		t.Fatalf("offer after delegated accept = %s, want RESERVED", got)
	}
	raw, event := sourceEvent(t, s1112Dispatch, "evt-s58-confirm", mktusecases.EventRequestReserved, "request", "req-s58-confirm", 2,
		map[string]any{"requestId": "req-s58-confirm", "organizationId": org.ID, "status": "reserved"})
	ingest(t, service, raw, event)
	if got := s58OfferStatus(t, offers, org.ID, offer.ID); got != mktmodels.OfferAccepted {
		t.Fatalf("offer after source confirmation = %s, want ACCEPTED", got)
	}
	var accepted int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization.offer.accepted.v1'`, offer.ID).Scan(&accepted)
	if accepted != 1 {
		t.Fatalf("organization.offer.accepted events = %d", accepted)
	}
	// The guard: ACCEPTED cannot move to EXPIRED.
	current, _ := offers.GetByID(ctx, org.ID, offer.ID)
	if err := offers.SetStatus(ctx, pool, org.ID, offer.ID, mktmodels.OfferExpired, current.Version, "SYSTEM", "test", "", ""); err == nil {
		t.Fatal("ACCEPTED -> EXPIRED must be refused by the repository guard")
	}
}

// TestSection58_RefusedReservationReleasesTheOffer: when the source releases
// the reservation, the offer returns to OFFERED, providers who lost the race
// see it again, and the refused acceptance's assignment is cancelled.
func TestSection58_RefusedReservationReleasesTheOffer(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	service := newOpportunityService(pool, false)
	offers := mktrepos.NewOfferRepository(pool)
	org := createOrganization(t, pool, "S58 Offer Release", "RC-S58-OFR")
	projection := seedProjection(t, pool, org.ID, "req-s58-release", mktmodels.ProjectionOffered)
	winner := seedProviderMembership(t, pool, org.ID, "drv-s58-win")
	loser := seedProviderMembership(t, pool, org.ID, "drv-s58-lose")
	offer, recipients := seedOfferWithRecipients(t, pool, org.ID, projection.ID, []*providermodels.Membership{winner, loser}, 5*time.Minute)

	result, err := service.AcceptOffer(ctx, mktusecases.OfferResponseInput{Actor: dispatchActor(*winner.ProviderID), OfferID: offer.ID,
		ClientResponseID: "client-s58-release", ExpectedVersion: recipients[0].Version, DispatchReservationID: "res-s58-release"})
	if err != nil {
		t.Fatal(err)
	}
	raw, event := sourceEvent(t, s1112Dispatch, "evt-s58-release", mktusecases.EventRequestReservationRelease, "request", "req-s58-release", 2,
		map[string]any{"requestId": "req-s58-release", "organizationId": org.ID, "status": "broadcasting"})
	ingest(t, service, raw, event)
	if got := s58OfferStatus(t, offers, org.ID, offer.ID); got != mktmodels.OfferOffered {
		t.Fatalf("offer after release = %s, want OFFERED", got)
	}
	var loserStatus, assignmentStatus string
	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_provider_offer_recipients WHERE offer_id=$1 AND membership_id=$2`, offer.ID, loser.ID).Scan(&loserStatus)
	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_provider_assignments WHERE id=$1`, result.Assignment.ID).Scan(&assignmentStatus)
	if loserStatus != mktmodels.RecipientPending || assignmentStatus != mktmodels.AssignmentCancelled {
		t.Fatalf("after release: loser recipient=%s assignment=%s", loserStatus, assignmentStatus)
	}
	var released int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization_offer.released.v1'`, offer.ID).Scan(&released)
	if released != 1 {
		t.Fatalf("organization_offer.released events = %d", released)
	}
}

// TestSection58_UnconfirmedReservationExpires: a RESERVED offer the source
// never confirms expires after the grace, and its assignment is cancelled.
func TestSection58_UnconfirmedReservationExpires(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	service := newOpportunityService(pool, false)
	offers := mktrepos.NewOfferRepository(pool)
	org := createOrganization(t, pool, "S58 Offer Expire", "RC-S58-OFE")
	projection := seedProjection(t, pool, org.ID, "req-s58-expire", mktmodels.ProjectionOffered)
	provider := seedProviderMembership(t, pool, org.ID, "drv-s58-expire")
	offer, recipients := seedOfferWithRecipients(t, pool, org.ID, projection.ID, []*providermodels.Membership{provider}, 5*time.Minute)
	result, err := service.AcceptOffer(ctx, mktusecases.OfferResponseInput{Actor: dispatchActor(*provider.ProviderID), OfferID: offer.ID,
		ClientResponseID: "client-s58-expire", ExpectedVersion: recipients[0].Version})
	if err != nil {
		t.Fatal(err)
	}
	// Within the grace nothing happens.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_organization_request_offers SET expires_at=now()-interval '1 minute' WHERE id=$1`, offer.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := service.ExpireOffers(ctx, 50); err != nil {
		t.Fatal(err)
	}
	if got := s58OfferStatus(t, offers, org.ID, offer.ID); got != mktmodels.OfferReserved {
		t.Fatalf("reserved offer inside the grace = %s", got)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_organization_request_offers SET expires_at=now()-interval '1 hour' WHERE id=$1`, offer.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := service.ExpireOffers(ctx, 50); err != nil {
		t.Fatal(err)
	}
	var assignmentStatus string
	_ = pool.QueryRow(ctx, `SELECT status FROM fleet_partner_provider_assignments WHERE id=$1`, result.Assignment.ID).Scan(&assignmentStatus)
	if got := s58OfferStatus(t, offers, org.ID, offer.ID); got != mktmodels.OfferExpired || assignmentStatus != mktmodels.AssignmentCancelled {
		t.Fatalf("after grace: offer=%s assignment=%s", got, assignmentStatus)
	}
}
