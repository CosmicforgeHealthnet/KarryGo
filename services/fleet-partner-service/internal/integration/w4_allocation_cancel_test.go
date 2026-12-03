package integration_test

import (
	"context"
	"errors"
	"testing"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/accesscontrol"
	walleththttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/companywallet/http"
	walletmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/companywallet/models"
	walletusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/companywallet/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/idempotency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// W4 (Section 59): POST /allocations/{id}/cancel. An allocation may be
// cancelled only while it has not been handed to payment-wallet-service.

func w4AppError(t *testing.T, err error) *apperrors.Error {
	t.Helper()
	var ae *apperrors.Error
	if !errors.As(err, &ae) {
		t.Fatalf("want an app error, got %v", err)
	}
	return ae
}

func TestW4AllocationCancel_RequesterCancelsBeforeSubmission(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	perJob := func(key string) walletusecases.AllocationInput {
		return walletusecases.AllocationInput{Tenant: f.tenant, MembershipID: f.membership,
			AllocationType: "PER_JOB", AmountMinor: 25_000, Currency: "NGN",
			BusinessReferenceType: "TRIP", BusinessReferenceID: "trp_cancel_1",
			ReasonCode: "JOB_COMPLETED", IdempotencyKey: key}
	}
	first, err := f.service.RequestAllocation(ctx, perJob("cancel-key-1"))
	if err != nil {
		t.Fatalf("request allocation: %v", err)
	}
	if first.Status != walletmodels.AllocationApproved {
		t.Fatalf("status = %s, want APPROVED (ready)", first.Status)
	}

	// A reason is mandatory.
	if _, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: f.tenant,
		AllocationID: first.ID}); err == nil || w4AppError(t, err).Status != 400 {
		t.Fatalf("cancel without reason: %v", err)
	}
	// A stale expected version is refused.
	if _, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: f.tenant,
		AllocationID: first.ID, Reason: "entered twice", ExpectedVersion: first.Version + 5}); err == nil ||
		w4AppError(t, err).Status != 409 {
		t.Fatalf("cancel stale version: %v", err)
	}

	cancelled, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: f.tenant,
		AllocationID: first.ID, Reason: "entered twice", ExpectedVersion: first.Version})
	if err != nil {
		t.Fatalf("cancel: %v", err)
	}
	if cancelled.Status != walletmodels.AllocationCancelled || cancelled.Version != first.Version+1 {
		t.Fatalf("cancelled = %s v%d", cancelled.Status, cancelled.Version)
	}
	// Replay is idempotent: same state, no second event.
	again, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: f.tenant,
		AllocationID: first.ID, Reason: "entered twice"})
	if err != nil || again.Status != walletmodels.AllocationCancelled || again.Version != cancelled.Version {
		t.Fatalf("replayed cancel: %+v %v", again.Status, err)
	}
	if n := rowsOutboxCount(t, f.pool, first.ID, "organization.provider_allocation.cancelled.v1"); n != 1 {
		t.Fatalf("cancelled events = %d, want 1", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1 AND action='wallet.provider_allocation.cancelled'`, first.ID); n != 1 {
		t.Fatalf("cancel audit records = %d", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_allocation_history WHERE instruction_id=$1 AND new_status='CANCELLED' AND safe_reason_code='CANCELLED_BY_REQUESTER'`, first.ID); n != 1 {
		t.Fatalf("cancel history rows = %d", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_allocation_instructions WHERE id=$1 AND cancellation_reason='entered twice' AND cancelled_by=$2 AND cancelled_at IS NOT NULL`, first.ID, f.tenant.ActorID); n != 1 {
		t.Fatalf("cancellation columns not recorded")
	}

	// The worker never submits a cancelled instruction.
	if err := f.service.RunPass(ctx, walletusecases.WorkerConfig{}); err != nil {
		t.Fatalf("worker pass: %v", err)
	}
	if len(f.wallet.submits) != 0 {
		t.Fatalf("a cancelled allocation was submitted to Wallet: %d", len(f.wallet.submits))
	}
	// The business purpose is free again: a corrected allocation is accepted.
	if _, err := f.service.RequestAllocation(ctx, perJob("cancel-key-2")); err != nil {
		t.Fatalf("replacement allocation after cancel: %v", err)
	}
}

func TestW4AllocationCancel_PendingApprovalAndAuthority(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	instruction, err := f.service.RequestAllocation(ctx, salaryAllocation(f, "cancel-pending"))
	if err != nil {
		t.Fatalf("request allocation: %v", err)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_provider_allocation_instructions SET status='PENDING_APPROVAL' WHERE id=$1`, instruction.ID); err != nil {
		t.Fatal(err)
	}
	colleague := f.tenant
	colleague.ActorID, colleague.OrganizationUserID = "usr_colleague", "usr_colleague"
	// Somebody else without the approve permission cannot cancel.
	if _, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: colleague,
		AllocationID: instruction.ID, Reason: "not mine"}); err == nil || w4AppError(t, err).Status != 403 {
		t.Fatalf("colleague cancel: %v", err)
	}
	// Another organization gets the safe not-found.
	foreign := tenant.Context{OrganizationID: "org_other", ActorType: tenant.ActorTypeOrganizationUser, ActorID: f.tenant.ActorID}
	if _, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: foreign,
		AllocationID: instruction.ID, Reason: "x", MayCancelOthers: true}); err == nil || w4AppError(t, err).Status != 404 {
		t.Fatalf("cross-tenant cancel: %v", err)
	}
	// An approver may cancel another person's pending request.
	cancelled, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: colleague,
		AllocationID: instruction.ID, Reason: "duplicate payroll run", MayCancelOthers: true})
	if err != nil || cancelled.Status != walletmodels.AllocationCancelled {
		t.Fatalf("approver cancel: %v", err)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_allocation_history WHERE instruction_id=$1 AND previous_status='PENDING_APPROVAL' AND safe_reason_code='CANCELLED_BY_APPROVER'`, instruction.ID); n != 1 {
		t.Fatalf("approver cancel history = %d", n)
	}
	// A cancelled request can no longer be decided.
	if _, err := f.service.DecideAllocation(ctx, colleague, instruction.ID, 0, true, "ok"); err == nil {
		t.Fatal("a cancelled allocation was approved")
	}
}

func TestW4AllocationCancel_RefusedOnceSubmittedUnknownOrTerminal(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	for i, status := range []string{"SUBMISSION_PENDING", "PROCESSING", "UNKNOWN", "RECONCILING", "FAILED_RETRYABLE", "REJECTED", "DEAD_LETTER"} {
		instruction, err := f.service.RequestAllocation(ctx, walletusecases.AllocationInput{Tenant: f.tenant,
			MembershipID: f.membership, AllocationType: "SALARY", AmountMinor: 700_000, Currency: "NGN",
			BusinessReferenceType: "PAYROLL_REFERENCE", BusinessReferenceID: "payroll-" + status,
			ReasonCode: "MONTHLY_SALARY", IdempotencyKey: "refuse-" + string(rune('a'+i))})
		if err != nil {
			t.Fatalf("request: %v", err)
		}
		if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_provider_allocation_instructions SET status=$2 WHERE id=$1`, instruction.ID, status); err != nil {
			t.Fatal(err)
		}
		if _, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: f.tenant,
			AllocationID: instruction.ID, Reason: "too late"}); err == nil || w4AppError(t, err).Status != 409 {
			t.Fatalf("cancel from %s: %v", status, err)
		}
	}

	// A real worker submission (APPROVED -> SUBMISSION_PENDING -> COMPLETED)
	// leaves nothing to cancel.
	done, err := f.service.RequestAllocation(ctx, salaryAllocation(f, "cancel-after-worker"))
	if err != nil {
		t.Fatal(err)
	}
	if err := f.service.RunPass(ctx, walletusecases.WorkerConfig{}); err != nil {
		t.Fatalf("worker pass: %v", err)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_provider_allocation_history WHERE instruction_id=$1 AND new_status='SUBMISSION_PENDING'`, done.ID); n != 1 {
		t.Fatalf("worker did not claim the instruction before submitting: %d", n)
	}
	if _, err := f.service.CancelAllocation(ctx, walletusecases.CancelAllocationInput{Tenant: f.tenant,
		AllocationID: done.ID, Reason: "too late"}); err == nil || w4AppError(t, err).Status != 409 {
		t.Fatalf("cancel after completion: %v", err)
	}
}

func TestW4AllocationCancel_HTTP(t *testing.T) {
	f := newWalletFixture(t, allFlagsOn(), completedWork{})
	ctx := context.Background()
	owner := rowsActor{Org: f.organization, Member: seedApprovalMember(t, f.pool, f.organization, "rol_system_owner", "w4-owner")}
	noRole := rowsActor{Org: f.organization, Member: seedApprovalMember(t, f.pool, f.organization, "", "w4-norole")}
	router := rowsRouter(t, f.pool, func(g *gin.RouterGroup, a *accesscontrol.Authorizer, _ *idempotency.Store) {
		walleththttp.NewHandler(f.service, a).RegisterTenantRoutes(g)
	})
	instruction, err := f.service.RequestAllocation(ctx, salaryAllocation(f, "cancel-http"))
	if err != nil {
		t.Fatal(err)
	}
	path := "/fleet-partner/v1/allocations/" + instruction.ID + "/cancel"
	rowsExpect(t, rowsDo(t, router, noRole, "POST", path, map[string]any{"reason": "x"}, nil), 403, "no permission")
	rowsExpect(t, rowsDo(t, router, owner, "POST", path, map[string]any{}, nil), 400, "missing reason")
	got := rowsExpect(t, rowsDo(t, router, owner, "POST", path, map[string]any{"reason": "wrong amount", "expectedVersion": instruction.Version}, nil), 200, "cancel").Object(t)
	if got["status"] != "CANCELLED" {
		t.Fatalf("cancel response: %v", got)
	}
	rowsExpect(t, rowsDo(t, router, owner, "POST", path, map[string]any{"reason": "wrong amount"}, nil), 200, "replay")
	rowsExpect(t, rowsDo(t, router, owner, "POST", "/fleet-partner/v1/allocations/pal_missing/cancel", map[string]any{"reason": "x"}, nil), 404, "missing")
}
