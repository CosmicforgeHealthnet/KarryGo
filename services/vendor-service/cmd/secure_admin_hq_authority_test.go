package main

import (
	"context"
	"errors"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/google/uuid"
)

// TestVendorSecureAdminMerchantPauseIsAuthorizedByHQNotVendorIAM proves the
// KG1 model for merchant and branch pause/reopen: an HQ staff member with no
// vendor_staff row or vendor role runs them on HQ permission, scope and
// approval alone, while Vendor's ACTIVE/PAUSED state machine, version fence
// and owner decision ledger still decide the effect.
func TestVendorSecureAdminMerchantPauseIsAuthorizedByHQNotVendorIAM(t *testing.T) {
	e := newVendorAdminFixture(t)
	ctx := context.Background()
	hq := e.actor
	hq.Staff = "hq-staff-" + uuid.NewString()[:8]
	var enrolled int
	if err := e.f.env.pool.QueryRow(ctx, `SELECT count(*) FROM vendor_staff WHERE id=$1`, hq.Staff).Scan(&enrolled); err != nil || enrolled != 0 {
		t.Fatalf("HQ staff unexpectedly enrolled in vendor IAM: %d %v", enrolled, err)
	}
	cmd := func(action, kind, id string, version int64, approver string) admincommand.Command {
		c := admincommand.Command{ContractVersion: e.svc.Spec.Contract, OperationID: uuid.NewString(), SubjectKind: kind, SubjectID: id, Action: action, ExpectedVersion: version, IdempotencyKey: uuid.NewString(), ReasonCode: "OPERATIONAL_REVIEW", Params: map[string]string{}, RequestedAt: time.Now().UTC().Add(-time.Second)}
		if approver != "" {
			c.Approval = &admincommand.Approval{ApprovalID: uuid.NewString(), ApproverRef: approver, IntentDigest: c.IntentDigest(hq.Staff, "case-1", e.scope), ApprovedAt: time.Now().UTC().Add(-time.Second)}
		}
		return c
	}
	business, branch := e.f.env.businessB, e.f.env.branchB
	e.enroll(t, "branches", branch)
	e.enroll(t, "merchants", business)
	var version int64
	if err := e.f.env.pool.QueryRow(ctx, `SELECT version FROM vendor_branches WHERE id=$1`, branch).Scan(&version); err != nil {
		t.Fatal(err)
	}
	if _, err := e.svc.Execute(ctx, hq, "case-1", e.scope, cmd("PAUSE_BRANCH", "branches", branch, version, "")); err == nil {
		t.Fatal("branch pause ran without an HQ approval")
	}
	if _, err := e.svc.Execute(ctx, hq, "case-1", e.scope, cmd("PAUSE_BRANCH", "branches", branch, version, hq.Staff)); err == nil {
		t.Fatal("branch pause approved by its executor")
	}
	if _, err := e.svc.Execute(ctx, hq, "case-1", e.scope, cmd("PAUSE_BRANCH", "branches", branch, version+3, "hq-approver")); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("stale version: %v", err)
	}
	receipt, err := e.svc.Execute(ctx, hq, "case-1", e.scope, cmd("PAUSE_BRANCH", "branches", branch, version, "hq-approver"))
	if err != nil || receipt.ResultingState != "PAUSED" {
		t.Fatalf("HQ branch pause without vendor IAM = %+v %v", receipt, err)
	}
	// The native state machine still refuses an illegal transition.
	if _, err := e.svc.Execute(ctx, hq, "case-1", e.scope, cmd("PAUSE_BRANCH", "branches", branch, version+1, "hq-approver")); err == nil {
		t.Fatal("pausing a paused branch was accepted")
	}
	var merchantVersion int64
	if err := e.f.env.pool.QueryRow(ctx, `SELECT version FROM vendor_businesses WHERE id=$1`, business).Scan(&merchantVersion); err != nil {
		t.Fatal(err)
	}
	if receipt, err = e.svc.Execute(ctx, hq, "case-1", e.scope, cmd("PAUSE_MERCHANT", "merchants", business, merchantVersion, "hq-approver")); err != nil || receipt.ResultingState != "PAUSED" {
		t.Fatalf("HQ merchant pause without vendor IAM = %+v %v", receipt, err)
	}
	var ledger int
	if err := e.f.env.pool.QueryRow(ctx, `SELECT count(*) FROM admin_owner_command_decisions WHERE staff_ref=$1 AND approver_ref='hq-approver'`, hq.Staff).Scan(&ledger); err != nil || ledger != 2 {
		t.Fatalf("owner ledger rows for HQ staff = %d %v", ledger, err)
	}
	var events int
	if err := e.f.env.pool.QueryRow(ctx, `SELECT count(*) FROM vendor_outbox WHERE aggregate_id IN ($1,$2) AND event_type IN ('vendor.branch.status_changed','vendor.business.status_changed')`, branch, business).Scan(&events); err != nil || events < 2 {
		t.Fatalf("native status events = %d %v", events, err)
	}
}
