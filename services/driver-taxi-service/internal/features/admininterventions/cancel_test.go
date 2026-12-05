package admininterventions

import (
	"context"
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/google/uuid"
)

func TestTaxiCancellationMigrationEmbedsSharedSchema(t *testing.T) {
	raw, err := os.ReadFile("../../../migrations/037_admin_booking_cancellations.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	body := strings.ReplaceAll(string(raw), "\r\n", "\n")
	if !strings.Contains(body, admincancel.Schema) || !strings.Contains(body, "-- shared-template-sha256: "+admincancel.SchemaSHA256()+"\n") {
		t.Fatal("Taxi cancellation migration drifted from shared/go/admincancel/schema.sql")
	}
}

func (e *env) ride(status string) string {
	e.t.Helper()
	ride := uuid.NewString()
	if _, err := e.db.Exec(context.Background(), `INSERT INTO taxi_bookings(id,customer_id,market_id,operating_zone_id,status) SELECT $1,$2,m.id,z.id,$3 FROM markets m JOIN operating_zones z ON z.market_id=m.id`, ride, uuid.NewString(), status); err != nil {
		e.t.Fatal(err)
	}
	e.enroll(KindIndependentRides, ride)
	return ride
}

// CANCEL_BOOKING on an independent ride records a request bound to the HQ
// approver, advances the ride's standing version and leaves the ride's own
// status to Taxi's CancelByCustomer path.
func TestPostgresTaxiCancelBookingRecordsRequestForOwnCancelPath(t *testing.T) {
	e := newEnv(t)
	ctx := context.Background()
	ride := e.ride("accepted")
	cancel := func(id string, expected int64) admincommand.Command {
		c := e.cmd(KindIndependentRides, id, "", "CANCEL_BOOKING", expected, map[string]string{"reason": "FRAUD_SIGNAL"})
		e.approve(&c, "staff-b")
		return c
	}
	unapproved := e.cmd(KindIndependentRides, ride, "", "CANCEL_BOOKING", 0, map[string]string{"reason": "FRAUD_SIGNAL"})
	// No second approval is required (owner decision 2026-12-05).
	if _, err := unapproved.Validate(e.svc.Spec, time.Now()); err != nil {
		t.Fatal("cancel refused without a second approval", err)
	}
	receipt, err := e.run(cancel(ride, 0))
	if err != nil || receipt.PriorState != StandingActive || receipt.ResultingState != StandingCancellationRequested || receipt.RecordedVersion != 1 {
		t.Fatal("cancel", err, receipt)
	}
	var status, approver string
	e.db.QueryRow(ctx, `SELECT status FROM taxi_bookings WHERE id=$1`, ride).Scan(&status)
	e.db.QueryRow(ctx, `SELECT approver_ref FROM admin_booking_cancellations WHERE decision_id=$1`, receipt.DecisionID).Scan(&approver)
	if status != "accepted" || approver != "staff-b" {
		t.Fatal("request", status, approver)
	}
	var ledger string
	e.db.QueryRow(ctx, `SELECT approver_ref FROM admin_owner_command_decisions WHERE decision_id=$1`, receipt.DecisionID).Scan(&ledger)
	if ledger != "staff-b" {
		t.Fatal("owner ledger approver", ledger)
	}
	if _, err := e.run(cancel(ride, 1)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("second pending cancellation", err)
	}
	if _, err := e.run(cancel(e.ride("in_progress"), 0)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("cancelled a ride in progress", err)
	}
	if _, err := e.run(cancel(e.ride("completed"), 0)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("cancelled a completed ride", err)
	}
	// Once the request finishes the standing returns to the ride's own state.
	if _, err := e.db.Exec(ctx, `UPDATE admin_booking_cancellations SET state='CANCELLED',outcome='CANCELLED_BY_ADMIN',finished_at=now() WHERE decision_id=$1`, receipt.DecisionID); err != nil {
		t.Fatal(err)
	}
	tx, err := e.db.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	if v, s, err := e.exec.Current(ctx, tx, KindIndependentRides, ride); err != nil || v != 1 || s != StandingActive {
		t.Fatal("current", v, s, err)
	}
}
