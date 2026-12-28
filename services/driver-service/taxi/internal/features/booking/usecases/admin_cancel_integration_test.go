package bookingusecases

import (
	"context"
	"testing"
	"time"

	bookingmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/models"
	availabilitymodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/models"
	"cosmicforge/logistics/shared/go/admincancel"
	"github.com/google/uuid"
)

func adminClaim(bookingID string) admincancel.Claimed {
	return admincancel.Claimed{Request: admincancel.Request{DecisionID: uuid.NewString(), SubjectKind: "independent-rides", BookingID: bookingID, ReasonCode: "FRAUD_SIGNAL", StaffRef: "staff-a", ApprovalID: uuid.NewString(), ApproverRef: "staff-b", RequestedAt: time.Now()}, Attempts: 1}
}

// The HQ cancellation runs CancelByCustomer: the ride is cancelled with an
// admin reason, the driver is released back to the pool, and a second
// delivery of the same request changes nothing.
func TestAdminCancellerRunsCustomerCancelPath(t *testing.T) {
	db := lifecycleTestDB(t)
	svc := newLifecycleService(db)
	bookingID, providerID := seedLifecycleFixture(t, db, bookingmodels.StatusAccepted, availabilitymodels.StateOffered)

	outcome, err := svc.AdminCanceller()(context.Background(), adminClaim(bookingID))
	if err != nil || outcome != admincancel.Cancelled("CANCELLED_BY_ADMIN") {
		t.Fatal(outcome, err)
	}
	var status, reason string
	if err := db.QueryRow(context.Background(), `SELECT status,cancel_reason FROM taxi_bookings WHERE id=$1`, bookingID).Scan(&status, &reason); err != nil {
		t.Fatal(err)
	}
	if status != "cancelled" || reason != "admin_cancelled:fraud_signal" {
		t.Fatal(status, reason)
	}
	if state, _ := operationalStateOf(t, db, providerID); state != string(availabilitymodels.StateAvailable) {
		t.Fatalf("driver not released: %s", state)
	}
	if outcome, err := svc.AdminCanceller()(context.Background(), adminClaim(bookingID)); err != nil || outcome != admincancel.Refused("ALREADY_ENDED") {
		t.Fatal(outcome, err)
	}
}

func TestAdminCancellerRefusesInProgressAndUnknownRides(t *testing.T) {
	db := lifecycleTestDB(t)
	svc := newLifecycleService(db)
	bookingID, _ := seedLifecycleFixture(t, db, bookingmodels.StatusInProgress, availabilitymodels.StateOnTrip)
	if outcome, err := svc.AdminCanceller()(context.Background(), adminClaim(bookingID)); err != nil || outcome != admincancel.Refused("IN_TRANSIT") {
		t.Fatal(outcome, err)
	}
	if outcome, err := svc.AdminCanceller()(context.Background(), adminClaim(uuid.NewString())); err != nil || outcome != admincancel.Refused("NOT_FOUND") {
		t.Fatal(outcome, err)
	}
}
