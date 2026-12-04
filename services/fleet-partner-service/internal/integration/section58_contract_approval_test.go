package integration_test

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	crmmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
	crmusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
)

// s58ContractApprovals is a CRM approval port whose decision the test sets.
type s58ContractApprovals struct{ decision string }

func (a *s58ContractApprovals) Request(context.Context, crmusecases.ApprovalRequestInput) (string, error) {
	return "apr_s58_contract", nil
}
func (a *s58ContractApprovals) RequireApproved(context.Context, string, string, map[string]any) error {
	switch a.decision {
	case "APPROVED":
		return nil
	case "REJECTED":
		return errorcodes.Conflict(errorcodes.ApprovalAlreadyResolved, "rejected")
	}
	return errorcodes.UnprocessableEntity(errorcodes.ApprovalQuorumNotMet, "pending")
}

// TestSection58_ContractApprovalDecisionMovesTheContract is the regression
// for the AWAITING_APPROVAL dead end: a pending approval keeps the contract
// waiting, an approval lets activation proceed (AWAITING_APPROVAL ->
// APPROVED -> ACTIVE in one call), and a rejection returns it to DRAFT via
// the worker, each with history and an outbox event.
func TestSection58_ContractApprovalDecisionMovesTheContract(t *testing.T) {
	f := newCRMFixture(t, allCRMFlagsOn())
	ctx := context.Background()
	approvals := &s58ContractApprovals{decision: "PENDING"}
	service := crmusecases.NewService(crmusecases.Options{Pool: f.pool, Repository: f.repo, Metrics: observability.NewMetrics(),
		Flags: allCRMFlagsOn(), Approvals: approvals, Events: events.NewDomainPublisher(events.NewOutboxRepository(f.pool)),
		TokenSecret: []byte("crm-token-secret-for-integration-tests"), ContactSecret: []byte("crm-contact-secret-for-integration-tests"), TokenTTL: 48 * time.Hour})
	customer := f.activeCustomer(t, "Approval Contracting Ltd")
	create := func(key string) crmmodels.Contract {
		contract, err := service.CreateContract(ctx, f.tenant, crmusecases.CreateContractInput{
			CustomerID: customer.ID, EffectiveFrom: time.Now().UTC().Add(-time.Hour),
			CommercialSnapshot: crmmodels.JSONMap{"currency": "NGN", "monthlyMinorUnits": 100000},
			TerminationTerms:   crmmodels.JSONMap{"noticeDays": 30}, IdempotencyKey: key})
		if err != nil {
			t.Fatal(err)
		}
		submitted, err := service.SubmitContract(ctx, f.tenant, contract.ID, contract.Version, key+"-submit", "", "")
		if err != nil || submitted.Status != crmmodels.ContractAwaitingApproval {
			t.Fatalf("submit = %+v %v", submitted, err)
		}
		return submitted
	}

	contract := create("s58-contract-a")
	if _, _, err := service.ActivateContract(ctx, f.tenant, contract.ID, crmusecases.ActivateContractInput{ExpectedVersion: contract.Version, IdempotencyKey: "s58-act-pending"}); err == nil {
		t.Fatal("activation with a pending approval must be refused")
	}
	if got, _ := service.GetContract(ctx, f.tenant, contract.ID); got.Status != crmmodels.ContractAwaitingApproval {
		t.Fatalf("pending approval moved the contract to %s", got.Status)
	}
	approvals.decision = "APPROVED"
	activated, _, err := service.ActivateContract(ctx, f.tenant, contract.ID, crmusecases.ActivateContractInput{ExpectedVersion: contract.Version, IdempotencyKey: "s58-act"})
	if err != nil || activated.Status != crmmodels.ContractActive {
		t.Fatalf("activate after approval = %+v %v", activated, err)
	}
	var history int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_contract_history WHERE contract_id=$1 AND previous_status='AWAITING_APPROVAL' AND new_status='APPROVED'`, contract.ID).Scan(&history)
	if history != 1 {
		t.Fatalf("AWAITING_APPROVAL -> APPROVED history rows = %d", history)
	}

	// Rejection: the worker returns the contract to DRAFT.
	rejected := create("s58-contract-b")
	approvals.decision = "REJECTED"
	if _, err := service.ResolveContractApprovals(ctx, crmusecases.WorkerConfig{BatchSize: 1000}); err != nil {
		t.Fatal(err)
	}
	if got, _ := service.GetContract(ctx, f.tenant, rejected.ID); got.Status != crmmodels.ContractDraft {
		t.Fatalf("rejected contract = %s, want DRAFT", got.Status)
	}
	var denied int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization.contract.approval_denied.v1'`, rejected.ID).Scan(&denied)
	if denied != 1 {
		t.Fatalf("approval_denied events = %d", denied)
	}

	// A denial found at activation is kept: the contract returns to DRAFT
	// even though activation is refused.
	third := create("s58-contract-c")
	if _, _, err := service.ActivateContract(ctx, f.tenant, third.ID, crmusecases.ActivateContractInput{ExpectedVersion: third.Version, IdempotencyKey: "s58-act-c"}); err == nil {
		t.Fatal("activation of a rejected contract must be refused")
	}
	if got, _ := service.GetContract(ctx, f.tenant, third.ID); got.Status != crmmodels.ContractDraft {
		t.Fatalf("contract rejected at activation = %s, want DRAFT", got.Status)
	}
}
