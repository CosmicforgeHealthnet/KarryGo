package adminintervention

import (
	"context"
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/availability"
	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"github.com/google/uuid"
)

func TestDispatchHQMigrationEmbedsSharedCancellationSchema(t *testing.T) {
	raw, err := os.ReadFile("../../../migrations/000085_admin_riders_and_booking_cancellations.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	body := strings.ReplaceAll(string(raw), "\r\n", "\n")
	if !strings.Contains(body, "-- shared-template-sha256: "+admincancel.SchemaSHA256()+"\n") || !strings.Contains(body, admincancel.Schema) {
		t.Fatal("Dispatch cancellation migration drifted from shared/go/admincancel/schema.sql")
	}
}

func (e *env) suspend(rider string, expected int64) admincommand.Command {
	c := e.cmd(SubjectRiders, rider, "SUSPEND_RIDER", expected, map[string]string{"reason": "CONDUCT"})
	e.approve(&c, "staff-b")
	return c
}

// An HQ-approved suspension deactivates the rider's account and takes the
// rider offline through Dispatch's own standing columns, records the HQ
// approver on the owner ledger, and is reversed only by REINSTATE_RIDER.
func TestPostgresDispatchRiderSuspendReinstateThroughOwnerLedger(t *testing.T) {
	e := setup(t)
	ctx := context.Background()
	e.exec(`INSERT INTO provider_availability(provider_id,status,verified_to_go_online) VALUES($1,'online',true)`, e.p1)
	e.authorize(SubjectRiders, e.p1)

	unapproved := e.cmd(SubjectRiders, e.p1, "SUSPEND_RIDER", 0, map[string]string{"reason": "CONDUCT"})
	// No second approval is required (owner decision 2026-12-05).
	if _, err := unapproved.Validate(e.spec, time.Now()); err != nil {
		t.Fatal("suspension refused without a second approval", err)
	}
	self := e.suspend(e.p1, 0)
	e.approve(&self, e.actor.Staff)
	if _, err := e.run(self); !errors.Is(err, adminpolicy.ErrDenied) {
		t.Fatal("requester approved own suspension", err)
	}
	receipt, err := e.run(e.suspend(e.p1, 0))
	if err != nil || receipt.PriorState != RiderActive || receipt.ResultingState != RiderAccountSuspended || receipt.Outcome != "RIDER_SUSPENDED_CONDUCT" || receipt.RecordedVersion != 1 {
		t.Fatal("suspend", err, receipt)
	}
	var active bool
	var status string
	e.scalar(`SELECT is_active FROM providers WHERE id=$1`, &active, e.p1)
	e.scalar(`SELECT status FROM provider_availability WHERE provider_id=$1`, &status, e.p1)
	if active || status != "offline" {
		t.Fatal("rider still active/online", active, status)
	}
	var approver string
	e.scalar(`SELECT approver_ref FROM admin_owner_command_decisions WHERE decision_id=$1`, &approver, receipt.DecisionID)
	if approver != "staff-b" {
		t.Fatal("owner ledger approver", approver)
	}
	// Dispatch's own going-online gate now refuses the rider.
	gate := availability.NewPostgresRepository(e.pool)
	if state, ok, err := gate.GetProviderGateState(ctx, e.p1); err != nil || !ok || state.IsActive {
		t.Fatal("availability gate still sees an active account", state, err)
	}
	if _, err := e.run(e.suspend(e.p1, 1)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("double suspension", err)
	}
	if v, s := e.current(SubjectRiders, e.p1); v != 1 || s != RiderAccountSuspended {
		t.Fatal("current", v, s)
	}

	reinstate := e.cmd(SubjectRiders, e.p1, "REINSTATE_RIDER", 1, nil)
	e.approve(&reinstate, "staff-c")
	receipt, err = e.run(reinstate)
	if err != nil || receipt.ResultingState != RiderActive || receipt.Outcome != "RIDER_REINSTATED" || receipt.RecordedVersion != 2 {
		t.Fatal("reinstate", err, receipt)
	}
	e.scalar(`SELECT is_active FROM providers WHERE id=$1`, &active, e.p1)
	e.scalar(`SELECT status FROM provider_availability WHERE provider_id=$1`, &status, e.p1)
	if !active || status != "offline" {
		t.Fatal("reinstated rider must be active but stay offline", active, status)
	}
	again := e.cmd(SubjectRiders, e.p1, "REINSTATE_RIDER", 2, nil)
	e.approve(&again, "staff-b")
	if _, err := e.run(again); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("reinstating an account HQ did not suspend", err)
	}
	if e.count(`SELECT count(*) FROM dispatch_admin_intervention_records WHERE subject_kind='riders' AND subject_id=$1`, e.p1) != 2 {
		t.Fatal("intervention records")
	}
	if _, err := e.pool.Exec(ctx, `DELETE FROM dispatch_rider_account_suspensions`); err == nil {
		t.Fatal("suspension evidence deleted")
	}
}

// A rider the account owner deactivated, or one on a live trip, is not
// suspended: HQ reassigns the mission first; a deactivated account is not
// HQ's to reinstate.
func TestPostgresDispatchRiderSuspensionRefusals(t *testing.T) {
	e := setup(t)
	e.exec(`UPDATE providers SET is_active=false WHERE id=$1`, e.p2)
	e.authorize(SubjectRiders, e.p2)
	if _, err := e.run(e.suspend(e.p2, 0)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("suspended a deactivated account", err)
	}
	e.trip("in_progress", "PICKED_UP")
	e.authorize(SubjectRiders, e.p1)
	if _, err := e.run(e.suspend(e.p1, 0)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("suspended a rider on a live trip", err)
	}
	var active bool
	e.scalar(`SELECT is_active FROM providers WHERE id=$1`, &active, e.p1)
	if !active || e.count(`SELECT count(*) FROM admin_owner_command_decisions`) != 0 {
		t.Fatal("refusal leaked an effect")
	}
	ctx := context.Background()
	tx, err := e.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	if _, _, err := e.svc.Executor.Current(ctx, tx, SubjectRiders, uuid.NewString()); !errors.Is(err, admincommand.ErrNotFound) {
		t.Fatal("unknown rider", err)
	}
}

func (e *env) booking(status string) string {
	e.t.Helper()
	var id string
	e.scalar(`INSERT INTO dispatch_bookings(customer_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone,status) VALUES($1,'A',6.5,3.3,'B',6.6,3.4,100,'R','+2348000000000',$2) RETURNING id::text`, &id, e.customer, status)
	return id
}

// CANCEL_BOOKING records a durable request bound to the decision and the HQ
// approver; it is never a direct state write. The request is then executed
// by the booking feature's own cancel path (see booking.AdminCanceller).
func TestPostgresDispatchCancelBookingRecordsRequestForOwnCancelPath(t *testing.T) {
	e := setup(t)
	ctx := context.Background()
	booking := e.booking("searching")
	e.authorize(SubjectBookings, booking)
	cancel := func(expected int64, approver string) admincommand.Command {
		c := e.cmd(SubjectBookings, booking, "CANCEL_BOOKING", expected, map[string]string{"reason": "SAFETY_CONCERN"})
		e.approve(&c, approver)
		return c
	}
	unapproved := e.cmd(SubjectBookings, booking, "CANCEL_BOOKING", 0, map[string]string{"reason": "SAFETY_CONCERN"})
	if _, err := unapproved.Validate(e.spec, time.Now()); err != nil {
		t.Fatal("cancel refused without a second approval", err)
	}
	receipt, err := e.run(cancel(0, "staff-b"))
	if err != nil || receipt.PriorState != "SEARCHING" || receipt.ResultingState != BookingCancellationPending || receipt.Outcome != "BOOKING_CANCELLATION_REQUESTED" {
		t.Fatal("cancel", err, receipt)
	}
	var status, state, approver, staff string
	e.scalar(`SELECT status FROM dispatch_bookings WHERE id=$1`, &status, booking)
	if status != "searching" {
		t.Fatal("admin command wrote the booking state directly", status)
	}
	e.scalar(`SELECT state FROM admin_booking_cancellations WHERE decision_id=$1`, &state, receipt.DecisionID)
	e.scalar(`SELECT approver_ref FROM admin_booking_cancellations WHERE decision_id=$1`, &approver, receipt.DecisionID)
	e.scalar(`SELECT staff_ref FROM admin_booking_cancellations WHERE decision_id=$1`, &staff, receipt.DecisionID)
	if state != admincancel.StateRequested || approver != "staff-b" || staff != e.actor.Staff {
		t.Fatal("request", state, approver, staff)
	}
	if _, err := e.run(cancel(1, "staff-c")); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("second cancellation while one is pending", err)
	}
	// The worker drives the owner's canceller and records its final outcome.
	worker := &admincancel.Worker{DB: e.pool, Name: "test", Cancel: func(_ context.Context, c admincancel.Claimed) (admincancel.Outcome, error) {
		if c.BookingID != booking || c.ApproverRef != "staff-b" {
			t.Fatalf("claimed %+v", c)
		}
		return admincancel.Cancelled("CANCELLED_BY_ADMIN"), nil
	}}
	if n, err := worker.RunOnce(ctx); err != nil || n != 1 {
		t.Fatal(n, err)
	}
	if v, s := e.current(SubjectBookings, booking); v != 1 || s != "SEARCHING" {
		t.Fatal("current after finished request", v, s)
	}

	// Once the package moves, the customer could not cancel; neither can HQ.
	_, transit := e.trip("in_progress", "PICKED_UP")
	e.authorize(SubjectBookings, transit)
	c := e.cmd(SubjectBookings, transit, "CANCEL_BOOKING", 0, map[string]string{"reason": "SAFETY_CONCERN"})
	e.approve(&c, "staff-b")
	if _, err := e.run(c); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("cancelled a booking in transit", err)
	}
	ended := e.booking("completed")
	e.authorize(SubjectBookings, ended)
	c = e.cmd(SubjectBookings, ended, "CANCEL_BOOKING", 0, map[string]string{"reason": "SAFETY_CONCERN"})
	e.approve(&c, "staff-b")
	if _, err := e.run(c); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("cancelled an ended booking", err)
	}
}
