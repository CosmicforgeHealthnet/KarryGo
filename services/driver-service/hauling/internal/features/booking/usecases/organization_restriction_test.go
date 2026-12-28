package bookingusecases

import (
	"context"
	"testing"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
	availabilityrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_availability/repositories"
)

// orgRestrictionGate restricts nobody by provider id, but reports the named
// providers as restricted through their Fleet organization or membership.
type orgRestrictionGate struct{ orgRestricted map[string]bool }

func (orgRestrictionGate) Restricted(context.Context, string, string, string) (bool, error) {
	return false, nil
}

func (g orgRestrictionGate) ProviderOrganizationRestricted(_ context.Context, providerID string) (bool, error) {
	return g.orgRestricted[providerID], nil
}

// TestMatch_OrganizationRestrictedProviderNotDispatched proves the open
// marketplace matcher skips a provider whose Fleet organization or
// membership is restricted (X4), while an unrestricted neighbour is offered.
func TestMatch_OrganizationRestrictedProviderNotDispatched(t *testing.T) {
	repo := newTrackingRepo(bookingmodels.Booking{
		ID: "b1", CustomerID: "c1", Status: bookingmodels.StatusPendingMatch,
		PickupLat: pickupLat, PickupLng: pickupLng, CargoWeightKg: 100,
	})
	store := &fakeStore{providers: []availabilityrepositories.ProviderStatus{
		{ProviderID: "org-restricted", TruckID: "t1", Lat: nearLat, Lng: nearLng},
		{ProviderID: "free", TruckID: "t2", Lat: nearLat, Lng: nearLng},
	}}
	svc := newMatchService(repo, store, allTrucks{capacity: 10000}, 25)
	svc.restrictions = orgRestrictionGate{orgRestricted: map[string]bool{"org-restricted": true}}

	svc.matchBooking(context.Background(), "b1", pickupLat, pickupLng)

	if store.matched["org-restricted"] != 0 {
		t.Fatalf("organization-restricted provider was offered the booking")
	}
	if store.matched["free"] == 0 {
		t.Fatalf("unrestricted provider was not offered the booking")
	}
}
