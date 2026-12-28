package bookingusecases

import (
	"context"
	"testing"
	"time"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
	"cosmicforge/logistics/shared/go/admincancel"
	"github.com/google/uuid"
)

func adminClaim(bookingID string) admincancel.Claimed {
	return admincancel.Claimed{Request: admincancel.Request{DecisionID: uuid.NewString(), SubjectKind: "missions", BookingID: bookingID, ReasonCode: "DUPLICATE_BOOKING", StaffRef: "staff-a", ApprovalID: uuid.NewString(), ApproverRef: "staff-b", RequestedAt: time.Now()}, Attempts: 1}
}

// The HQ cancellation runs CancelBooking itself (match cancel, lock release,
// provider notification, refund of held escrow); a redelivered request finds
// the booking ended and changes nothing.
func TestAdminCancellerRunsCustomerCancelPath(t *testing.T) {
	repo := newTrackingRepo(bookingmodels.Booking{ID: "b1", CustomerID: "c1", ProviderID: ptr("p1"), Status: bookingmodels.StatusAccepted})
	store := &fakeStore{locks: map[string]string{"p1": "b1"}, matched: map[string]int{}}
	svc := newMatchServiceWithWindow(repo, store, allTrucks{capacity: 10000}, 25, 2)

	outcome, err := svc.AdminCanceller()(context.Background(), adminClaim("b1"))
	if err != nil || outcome != admincancel.Cancelled("CANCELLED_BY_ADMIN") {
		t.Fatal(outcome, err)
	}
	if got := repo.statusOf("b1"); got != bookingmodels.StatusCancelled {
		t.Fatalf("status %s", got)
	}
	if _, held := store.locks["p1"]; held {
		t.Fatal("provider lock not released by the cancel path")
	}
	if outcome, err := svc.AdminCanceller()(context.Background(), adminClaim("b1")); err != nil || outcome != admincancel.Refused("ALREADY_ENDED") {
		t.Fatal(outcome, err)
	}
}

func TestAdminCancellerRefusesPickedUpBooking(t *testing.T) {
	repo := newTrackingRepo(bookingmodels.Booking{ID: "b1", CustomerID: "c1", ProviderID: ptr("p1"), Status: bookingmodels.StatusPickedUp})
	svc := lifecycleService(repo)
	if outcome, err := svc.AdminCanceller()(context.Background(), adminClaim("b1")); err != nil || outcome != admincancel.Refused("IN_TRANSIT") {
		t.Fatal(outcome, err)
	}
	if got := repo.statusOf("b1"); got != bookingmodels.StatusPickedUp {
		t.Fatalf("status changed to %s", got)
	}
}
