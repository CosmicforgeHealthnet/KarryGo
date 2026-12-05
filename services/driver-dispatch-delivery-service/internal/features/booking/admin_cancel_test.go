package booking

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/admincancel"
	"github.com/google/uuid"
)

func claimed(bookingID string) admincancel.Claimed {
	return admincancel.Claimed{Request: admincancel.Request{DecisionID: uuid.NewString(), SubjectKind: "bookings", BookingID: bookingID, ReasonCode: "SAFETY_CONCERN", StaffRef: "staff-a", ApprovalID: uuid.NewString(), ApproverRef: "staff-b", RequestedAt: time.Now()}, Attempts: 1}
}

// The HQ cancellation runs the customer cancel path itself: the broadcast is
// cancelled and held escrow is refunded through the wallet with exactly the
// key a customer cancel would use.
func TestAdminCancellerUsesCustomerCancelPathAndWalletRefund(t *testing.T) {
	repo := newFakeRepo()
	broadcast := &fakeBroadcast{repo: repo}
	payments := &fakePayments{}
	service := newTestService(repo, broadcast, &fakeTrips{}, &fakeLive{}, payments)
	view := createSearchingBooking(t, service)

	outcome, err := service.AdminCanceller()(context.Background(), claimed(view.ID))
	if err != nil || outcome != admincancel.Cancelled("CANCELLED_BY_ADMIN") {
		t.Fatal(outcome, err)
	}
	if len(broadcast.cancelled) != 1 || len(payments.refunds) != 1 || payments.refunds[0].idemKey != "refund-booking-"+view.ID {
		t.Fatalf("broadcast=%v refunds=%v", broadcast.cancelled, payments.refunds)
	}
	state, _, _ := repo.GetWithDerivedState(context.Background(), view.ID)
	if state.WireStatus() != WireCancelled || state.Booking.CancelReason != "admin_cancelled:safety_concern" {
		t.Fatalf("booking %+v", state.Booking)
	}
	// A second delivery of the same request finds the booking ended and
	// refunds nothing again.
	outcome, err = service.AdminCanceller()(context.Background(), claimed(view.ID))
	if err != nil || outcome != admincancel.Refused("ALREADY_ENDED") || len(payments.refunds) != 1 {
		t.Fatal(outcome, err, payments.refunds)
	}
}

func TestAdminCancellerRefusesInTransitAndRetriesAcceptRace(t *testing.T) {
	repo := newFakeRepo()
	broadcast := &fakeBroadcast{repo: repo}
	payments := &fakePayments{}
	service := newTestService(repo, broadcast, &fakeTrips{}, &fakeLive{}, payments)
	transit := createSearchingBooking(t, service)
	repo.mu.Lock()
	repo.broadcast[transit.ID] = "accepted"
	repo.tripID[transit.ID] = uuid.NewString()
	repo.tripState[transit.ID] = "in_progress"
	repo.mu.Unlock()
	if outcome, err := service.AdminCanceller()(context.Background(), claimed(transit.ID)); err != nil || outcome != admincancel.Refused("IN_TRANSIT") {
		t.Fatal(outcome, err)
	}

	racing := createSearchingBooking(t, service)
	broadcast.acceptOnRead = func(bookingID string) {
		repo.mu.Lock()
		repo.broadcast[bookingID] = "accepted"
		repo.mu.Unlock()
	}
	if _, err := service.AdminCanceller()(context.Background(), claimed(racing.ID)); err == nil {
		t.Fatal("a rider-just-assigned conflict must be retried, not finalized")
	}
	if len(payments.refunds) != 0 {
		t.Fatalf("no refund may fire: %v", payments.refunds)
	}
	if outcome, err := service.AdminCanceller()(context.Background(), claimed(uuid.NewString())); err != nil || outcome != admincancel.Refused("NOT_FOUND") {
		t.Fatal(outcome, err)
	}
}
