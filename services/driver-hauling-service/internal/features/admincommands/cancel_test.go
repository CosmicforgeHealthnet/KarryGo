package admincommands

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/admincommand"
)

func TestHaulingCancellationMigrationEmbedsSharedSchema(t *testing.T) {
	raw, err := os.ReadFile(migrationDir + "042_admin_booking_cancellations.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	body := strings.ReplaceAll(string(raw), "\r\n", "\n")
	if !strings.Contains(body, admincancel.Schema) || !strings.Contains(body, "-- shared-template-sha256: "+admincancel.SchemaSHA256()+"\n") {
		t.Fatal("Hauling cancellation migration drifted from shared/go/admincancel/schema.sql")
	}
}

// CANCEL_BOOKING on a haulage booking records a request bound to the HQ
// approver and the booking's own tenant, advances the booking's head and
// leaves the booking's status to Hauling's CancelBooking path.
func TestPostgresHaulingCancelBookingRecordsRequestForOwnCancelPath(t *testing.T) {
	w := newWorld(t)
	ctx := context.Background()
	w.allow(subjectMissions, w.booking, w.scope)
	unapproved := w.command(subjectMissions, w.booking, "CANCEL_BOOKING", "", 0, map[string]string{"reason": "DUPLICATE_BOOKING"})
	// No second approval is required (owner decision 2026-12-05).
	if _, err := unapproved.Validate(w.spec, time.Now()); err != nil {
		t.Fatal("cancel refused without a second approval", err)
	}
	// A carried HQ approval is still recorded in the request and owner ledger.
	approved := w.command(subjectMissions, w.booking, "CANCEL_BOOKING", "", 0, map[string]string{"reason": "DUPLICATE_BOOKING"})
	w.approve(&approved, "staff-b", w.scope)
	receipt := w.must(approved)
	if receipt.PriorState != "PENDING_MATCH" || receipt.ResultingState != stateCancellationRequested || receipt.Outcome != missionCancellationOutcome || receipt.RecordedVersion != 1 {
		t.Fatal("receipt", receipt)
	}
	if status := w.scalar(`SELECT status FROM haulage_bookings WHERE id=$1`, w.booking); status != "pending_match" {
		t.Fatal("admin command wrote the booking state directly", status)
	}
	if approver := w.scalar(`SELECT approver_ref FROM admin_booking_cancellations WHERE decision_id=$1`, receipt.DecisionID); approver != "staff-b" {
		t.Fatal("request approver", approver)
	}
	if approver := w.scalar(`SELECT approver_ref FROM admin_owner_command_decisions WHERE decision_id=$1`, receipt.DecisionID); approver != "staff-b" {
		t.Fatal("owner ledger approver", approver)
	}
	w.expect(w.command(subjectMissions, w.booking, "CANCEL_BOOKING", "", 1, map[string]string{"reason": "DUPLICATE_BOOKING"}), admincommand.ErrRejected)

	picked := w.seedBooking("picked_up", w.provider, w.truck, 5000)
	w.allow(subjectMissions, picked, w.scope)
	w.expect(w.command(subjectMissions, picked, "CANCEL_BOOKING", "", 0, map[string]string{"reason": "SAFETY_CONCERN"}), admincommand.ErrRejected)

	tx, err := w.db.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	if v, s, err := w.exec.Current(ctx, tx, subjectMissions, w.booking); err != nil || v != 1 || s != stateCancellationRequested {
		t.Fatal("current", v, s, err)
	}
}
