package main

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/database"
	"cosmicforge/logistics/services/vendor-service/internal/features/adminresources"
	staffrepositories "cosmicforge/logistics/services/vendor-service/internal/features/staff/repositories"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminowner"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

// TestVendorSecureAdminPlatformStaffAccessAndOnboardingReads proves HQ sees a
// vendor business's staff IAM and KYB state without contact details, and that
// a platform staff suspension runs through Vendor's own staff state machine:
// sessions are revoked, the vendor cannot lift it, HQ reinstates only what the
// platform suspended; no step needs a second approval (owner decision 2026-12-05).
func TestVendorSecureAdminPlatformStaffAccessAndOnboardingReads(t *testing.T) {
	if dsn := os.Getenv("VENDOR_SERVICE_TEST_DATABASE_URL"); dsn != "" {
		ctx, cancel := context.WithTimeout(context.Background(), 120*time.Second)
		pool, err := pgxpool.New(ctx, dsn)
		if err != nil {
			cancel()
			t.Fatal(err)
		}
		err = database.ApplyMigrations(ctx, pool, "../migrations")
		pool.Close()
		cancel()
		if err != nil {
			t.Fatal(err)
		}
	}
	e := newVendorAdminFixture(t)
	ctx := context.Background()
	pool := e.f.env.pool
	business, target := e.f.env.businessB, e.f.staffB
	source := adminresources.Source()

	read := func(kind, id string) adminowner.Resource {
		t.Helper()
		tx, err := pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback(ctx)
		item, err := source.Read(ctx, tx, kind, id, true)
		if err != nil {
			t.Fatalf("read %s %s: %v", kind, id, err)
		}
		if err := adminowner.ValidateResource(item, adminowner.VendorProfile().Definitions[kind], true); err != nil {
			t.Fatalf("%s projection outside its contract: %v", kind, err)
		}
		return item
	}
	counter := func(item adminowner.Resource, name string) int64 {
		for _, c := range item.Counters {
			if c.Name == name && c.Value != nil {
				return *c.Value
			}
		}
		return -1
	}
	dimension := func(item adminowner.Resource, name string) string {
		for _, d := range item.Dimensions {
			if d.Name == name && d.Value != nil {
				return *d.Value
			}
		}
		return ""
	}

	// Reads: staff access state, assignments, the business's own roles, KYB.
	e.f.env.exec(ctx, `INSERT INTO vendor_sessions(id,staff_id,refresh_token_hash,expires_at) VALUES($1,$2,'test-hash',now()+interval '1 hour')`, "kg4-session-"+uuid.NewString(), target)
	staff := read("staff-members", target)
	if staff.Status == nil || *staff.Status != "ACTIVE" || counter(staff, "active_role_assignments") < 1 || counter(staff, "active_sessions") != 1 {
		t.Fatalf("staff projection = %+v", staff)
	}
	var assignment, role string
	if err := pool.QueryRow(ctx, `SELECT a.id, r.id FROM vendor_staff_role_assignments a JOIN vendor_roles r ON r.id=a.role_id WHERE a.staff_id=$1 AND r.vendor_id=$2`, target, business).Scan(&assignment, &role); err != nil {
		t.Fatal(err)
	}
	if item := read("staff-role-assignments", assignment); item.Status == nil || *item.Status != "ACTIVE" || dimension(item, "role_code") == "" {
		t.Fatalf("assignment projection = %+v", item)
	}
	if item := read("staff-roles", role); item.Label == nil || counter(item, "permissions") < 1 || counter(item, "active_assignments") < 1 {
		t.Fatalf("role projection = %+v", item)
	}
	e.f.env.exec(ctx, `INSERT INTO vendor_onboarding_profiles(business_id,status) VALUES($1,'PENDING_REVIEW') ON CONFLICT(business_id) DO UPDATE SET status='PENDING_REVIEW'`, business)
	if item := read("onboarding-profiles", business); item.Status == nil || *item.Status != "PENDING_REVIEW" || counter(item, "submitted_documents") != 0 {
		t.Fatalf("onboarding projection = %+v", item)
	}
	// System roles are shared, not a business's own: not listed as staff-roles.
	tx, _ := pool.Begin(ctx)
	if _, err := source.Read(ctx, tx, "staff-roles", "role_branch_manager", false); err == nil {
		t.Fatal("a shared system role was disclosed as a business role")
	}
	tx.Rollback(ctx)

	e.enroll(t, "staff-members", target)
	version := *staff.SourceVersion
	suspend := func(v int64) admincommand.Command {
		return e.cmd("SUSPEND_VENDOR_STAFF_ACCESS", "staff-members", target, "", v, map[string]string{"reason": "ACCOUNT_COMPROMISE"})
	}
	reinstate := func(v int64) admincommand.Command {
		return e.cmd("REINSTATE_VENDOR_STAFF_ACCESS", "staff-members", target, "", v, map[string]string{})
	}

	// No second approval is required (owner decision 2026-12-05); a carried
	// approval decided by the executor is still refused.
	self := suspend(version)
	self.Approval = &admincommand.Approval{ApprovalID: uuid.NewString(), ApproverRef: e.actor.Staff, IntentDigest: self.IntentDigest(e.actor.Staff, "case-1", e.scope), ApprovedAt: time.Now().UTC().Add(-time.Second)}
	if _, err := e.svc.Execute(ctx, e.actor, "case-1", e.scope, self); err == nil {
		t.Fatal("platform suspension approved by its executor")
	}
	if _, err := e.svc.Execute(ctx, e.actor, "case-1", e.scope, suspend(version+5)); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("stale version: %v", err)
	}
	receipt, err := e.svc.Execute(ctx, e.actor, "case-1", e.scope, suspend(version))
	if err != nil || receipt.ResultingState != "SUSPENDED_BY_PLATFORM" {
		t.Fatalf("platform suspension = %+v %v", receipt, err)
	}
	var revoked int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM vendor_sessions WHERE staff_id=$1 AND revoked_at IS NOT NULL AND revoked_reason='staff_platform_suspended'`, target).Scan(&revoked); err != nil || revoked != 1 {
		t.Fatalf("sessions not revoked: %d %v", revoked, err)
	}
	var audited, events int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM vendor_audit_log WHERE aggregate_id=$1 AND actor_type='hq_staff' AND action='staff.platform_suspended'`, target).Scan(&audited); err != nil || audited != 1 {
		t.Fatalf("audit rows %d %v", audited, err)
	}
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM vendor_outbox WHERE aggregate_id=$1 AND event_type='vendor.staff.suspended'`, target).Scan(&events); err != nil || events != 1 {
		t.Fatalf("outbox events %d %v", events, err)
	}
	if _, err := e.svc.Execute(ctx, e.actor, "case-1", e.scope, suspend(version+1)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("second platform suspension: %v", err)
	}
	// The vendor business cannot lift a platform suspension.
	repo := staffrepositories.NewStaffRepository(pool)
	if err := repo.SetStatus(ctx, business, target, "active", nil, version+1); !errors.Is(err, staffrepositories.ErrVersionConflict) {
		t.Fatalf("vendor lifted a platform suspension: %v", err)
	}
	if receipt, err = e.svc.Execute(ctx, e.actor, "case-1", e.scope, reinstate(version+1)); err != nil || receipt.ResultingState != "ACTIVE" {
		t.Fatalf("reinstate = %+v %v", receipt, err)
	}
	if _, err := e.svc.Execute(ctx, e.actor, "case-1", e.scope, reinstate(version+2)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("reinstating an active member: %v", err)
	}
	// A vendor's own suspension stays the vendor's: HQ may escalate it to a
	// platform suspension but cannot reinstate it.
	if err := repo.SetStatus(ctx, business, target, "suspended", nil, version+2); err != nil {
		t.Fatal(err)
	}
	if got := read("staff-members", target); *got.Status != "SUSPENDED_BY_VENDOR" || dimension(got, "suspension_source") != "VENDOR" {
		t.Fatalf("vendor suspension projection = %+v", got)
	}
	if _, err := e.svc.Execute(ctx, e.actor, "case-1", e.scope, reinstate(version+3)); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("HQ reinstated a vendor suspension: %v", err)
	}
	if receipt, err = e.svc.Execute(ctx, e.actor, "case-1", e.scope, suspend(version+3)); err != nil || receipt.ResultingState != "SUSPENDED_BY_PLATFORM" || receipt.PriorState != "SUSPENDED_BY_VENDOR" {
		t.Fatalf("escalation = %+v %v", receipt, err)
	}
}
