package booking

import (
	"context"
	"cosmicforge/logistics/shared/go/geo"
	"cosmicforge/logistics/shared/go/routing"
	"github.com/google/uuid"
	"testing"
	"time"
)

type recoveryRouteFetcher struct{ called chan struct{} }

func (r recoveryRouteFetcher) Route(context.Context, geo.Point, geo.Point, routing.TravelMode) (routing.Route, error) {
	r.called <- struct{}{}
	return routing.Route{Polyline: "road-geometry", DistanceM: 1234, DurationS: 180}, nil
}
func TestCommerceTrackingRecoversGeometryWithoutChangingAgreedFare(t *testing.T) {
	repo := newFakeRepo()
	id := uuid.NewString()
	repo.bookings[id] = &Booking{ID: id, CustomerID: testCustomer, Status: StatusAccepted, ProviderID: contactRider, PickupLat: 7.4, PickupLng: 3.9, DropoffLat: 7.41, DropoffLng: 3.91, FareAmount: 108250}
	service := NewService(repo, nil, nil, nil, nil, &noopEvents{}, 10).WithRoutes(recoveryRouteFetcher{make(chan struct{}, 4)})
	for i := 0; i < 2; i++ {
		if _, err := service.GetBooking(context.Background(), testCustomer, id); err != nil {
			t.Fatal(err)
		}
	}
	deadline := time.After(time.Second)
	for {
		repo.mu.Lock()
		saved := repo.bookings[id]
		repo.mu.Unlock()
		if saved.RouteDropoffPolyline != "" {
			if saved.FareAmount != 108250 {
				t.Fatal("tracking changed the agreed fare")
			}
			break
		}
		select {
		case <-deadline:
			t.Fatal("missing route was not recovered")
		case <-time.After(time.Millisecond):
		}
	}
	if len(service.routes.(recoveryRouteFetcher).called) != 1 {
		t.Fatal("repeated polling started duplicate route requests")
	}
}
