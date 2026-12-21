package admincommands_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/google/uuid"

	"cosmicforge/logistics/services/verification-compliance-service/internal/features/admincommands"
	"cosmicforge/logistics/services/verification-compliance-service/internal/features/adminresources"
	"cosmicforge/logistics/services/verification-compliance-service/internal/features/providers"
	"cosmicforge/logistics/services/verification-compliance-service/internal/testdb"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/admincontext"
	contextfixture "cosmicforge/logistics/shared/go/admincontext/testfixture"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/adminpolicy"
	policyfixture "cosmicforge/logistics/shared/go/adminpolicy/testfixture"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

func newKindHarness(t *testing.T, kind string) *harness {
	pool := testdb.Fresh(t)
	scope := adminpolicy.Scope{Product: "karryam", Market: "TEST-MARKET", Zone: "TEST-ZONE", Organization: "TEST-ORGANIZATION", Tenant: "TEST-TENANT"}
	spec := admincommands.Spec()
	definition := adminowner.VerificationProfile().Definitions[kind]
	policy := policyfixture.New(t, scope, spec.Owner, spec.Capability, spec.Contract)
	policy.Document.ID = "c6-" + uuid.NewString()
	for _, capability := range []string{spec.ReadCapability, definition.Capability} {
		rule := policy.Document.Rules[0]
		rule.Capability, rule.Permission = capability, capability
		if capability != spec.ReadCapability {
			rule.SourceContract = definition.SourceContract
		}
		policy.Document.Rules = append(policy.Document.Rules, rule)
	}
	policy.Sign(t)
	issuer := contextfixture.New(t, spec.Owner)
	contexts := &admincontext.Store{DB: pool, Authority: issuer.Authority, Reader: adminresources.Source()}
	service := &admincommand.Service{Spec: spec, DB: pool, Policy: policy.Engine, Contexts: contexts, Executor: admincommands.Executor{}, WriteEnabled: true, ReadEnabled: true}
	return &harness{pool: pool, service: service, scope: scope, issuer: issuer, stores: contexts, spec: spec}
}

func (h *harness) authorizeKind(t *testing.T, kind, id string) {
	t.Helper()
	ctx := context.Background()
	tx, err := h.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	binding, err := adminresources.Source().Binding(ctx, tx, kind, id)
	_ = tx.Rollback(ctx)
	if err != nil {
		t.Fatal(err)
	}
	approval := h.issuer.Approval("c6-"+uuid.NewString(), kind, id, h.spec.Capability, binding, h.scope)
	approval.Capabilities = append(approval.Capabilities, h.spec.ReadCapability, adminowner.VerificationProfile().Definitions[kind].Capability)
	if err = h.stores.Import(ctx, h.issuer.Sign(t, approval), time.Now()); err != nil {
		t.Fatal(err)
	}
}

func providerCommand(h *harness, kind, id, action string, version int64, params map[string]string) admincommand.Command {
	if params == nil {
		params = map[string]string{}
	}
	return admincommand.Command{ContractVersion: h.spec.Contract, OperationID: uuid.NewString(), SubjectKind: kind, SubjectID: id, Action: action, ExpectedVersion: version,
		IdempotencyKey: uuid.NewString(), ReasonCode: "HQ_REVIEW", Params: params, RequestedAt: time.Now().UTC().Add(-time.Second)}
}

// A single authorized reviewer decides, suspends and restores a rider.
func TestHQDecidesProviderCasesThroughTheBridge(t *testing.T) {
	h := newKindHarness(t, "provider-cases")
	ctx := context.Background()
	staff := "hq-staff-" + uuid.NewString()
	// No native operator grant: HQ permissions and approvals are the authority (KG1).
	who := actor(staff, h.spec, h.scope)

	req := vi.IntakeRequest{ContractVersion: vi.IntakeContract, Product: vi.Product, SourceService: vi.SourceDispatch, SubjectType: vi.SubjectDispatchRider,
		SubjectID: "rider-" + uuid.NewString(), SubmissionRef: "s1", Documents: []vi.Document{{Kind: "GOVT_ID", MediaObjectID: "m-1"}}, SubmittedAt: time.Now()}
	req.IdempotencyKey = vi.IdempotencyKey(req.SourceService, req.SubjectType, req.SubjectID, req.SubmissionRef)
	c, _, err := providers.Intake(ctx, h.pool, req)
	if err != nil {
		t.Fatal(err)
	}
	h.authorizeKind(t, "provider-cases", c.ID)

	if _, err = h.service.Execute(ctx, who, "case-1", h.scope, providerCommand(h, "provider-cases", c.ID, "APPROVE", 1, nil)); !errors.Is(err, admincommand.ErrInvalid) {
		t.Fatalf("APPROVE without HQ approval accepted: %v", err)
	}
	if _, err = h.service.Execute(ctx, who, "case-1", h.scope, providerCommand(h, "provider-cases", c.ID, "REQUEST_MORE_INFO", 1, nil)); !errors.Is(err, admincommand.ErrInvalid) {
		t.Fatalf("REQUEST_MORE_INFO without reason accepted: %v", err)
	}
	cmd := providerCommand(h, "provider-cases", c.ID, "APPROVE", 1, nil)
	if _, err := h.service.Execute(ctx, actor(req.SubjectID, h.spec, h.scope), "case-1", h.scope, cmd); !errors.Is(err, adminpolicy.ErrDenied) {
		t.Fatalf("self verification: %v", err)
	}
	receipt, err := h.service.Execute(ctx, who, "case-1", h.scope, cmd)
	if err != nil || receipt.PriorState != vi.StatusPendingReview || receipt.ResultingState != vi.StatusVerified {
		t.Fatalf("approve: %+v %v", receipt, err)
	}
	if _, err = h.service.Execute(ctx, who, "case-1", h.scope, providerCommand(h, "provider-cases", c.ID, "SUSPEND", 2, map[string]string{"reason": "FRAUD_SIGNAL"})); !errors.Is(err, admincommand.ErrInvalid) {
		t.Fatalf("SUSPEND without HQ approval accepted: %v", err)
	}
	if receipt, err = h.service.Execute(ctx, who, "case-1", h.scope, approve(providerCommand(h, "provider-cases", c.ID, "SUSPEND", 2, map[string]string{"reason": "FRAUD_SIGNAL"}), staff, "hq-approver", h.scope)); err != nil || receipt.ResultingState != vi.StatusSuspended {
		t.Fatalf("suspend: %+v %v", receipt, err)
	}
	if receipt, err = h.service.Execute(ctx, who, "case-1", h.scope, providerCommand(h, "provider-cases", c.ID, "APPROVE", 3, nil)); err != nil || receipt.ResultingState != vi.StatusVerified || receipt.ApprovalID != "" {
		t.Fatalf("restore: %+v %v", receipt, err)
	}
	var callbacks int
	if err = h.pool.QueryRow(ctx, `SELECT count(*) FROM verification_outbox WHERE aggregate_id=$1 AND event_type=$2 AND delivery_target=$3`, c.ID, providers.CallbackEventType, vi.SourceDispatch).Scan(&callbacks); err != nil || callbacks != 3 {
		t.Fatalf("callbacks=%d %v", callbacks, err)
	}
	var decidedBy string
	if err = h.pool.QueryRow(ctx, `SELECT decided_by FROM provider_verification_case_history WHERE case_id=$1::uuid AND source_version=2`, c.ID).Scan(&decidedBy); err != nil || decidedBy != "staff:"+staff {
		t.Fatalf("history decider %q %v", decidedBy, err)
	}
}

// The generic vocabulary also drives the existing families' own transitions.
func TestGenericDecisionsMapOntoExistingFamilies(t *testing.T) {
	in := admincommand.Execution{Command: admincommand.Command{SubjectKind: "vendor-cases", Action: "REQUEST_MORE_INFO", Params: map[string]string{"reason": "DOCUMENT_EXPIRED"}}}
	out := admincommands.Generic(in)
	if out.Action != "REQUEST_REMEDIATION" || out.ReasonCode != "DOCUMENT_EXPIRED" || out.Params["remediation"] != "PROVIDE_ADDITIONAL_DOCUMENT" {
		t.Fatalf("vendor mapping %+v", out)
	}
	for action, want := range map[string]string{"APPROVE": "APPROVE_ORGANIZATION", "REJECT": "REJECT_ORGANIZATION", "SUSPEND": "SUSPEND_ORGANIZATION", "REQUEST_MORE_INFO": "REQUEST_ORGANIZATION_CHANGES"} {
		got := admincommands.Generic(admincommand.Execution{Command: admincommand.Command{SubjectKind: "organization-submissions", Action: action, Params: map[string]string{"reason": "OTHER_REVIEWED"}}})
		if got.Action != want {
			t.Fatalf("%s -> %s", action, got.Action)
		}
	}
	if got := admincommands.Generic(admincommand.Execution{Command: admincommand.Command{SubjectKind: "vendor-cases", Action: "APPROVE_CASE"}}); got.Action != "APPROVE_CASE" {
		t.Fatal("existing actions must pass through unchanged")
	}
	spec := admincommand.VerificationSpec()
	for _, action := range []string{"APPROVE", "SUSPEND"} {
		if !spec.Actions[action].RequiresApproval {
			t.Fatalf("%s must require HQ approval", action)
		}
	}
	for _, action := range []string{"REJECT", "REQUEST_MORE_INFO"} {
		if spec.Actions[action].RequiresApproval {
			t.Fatalf("%s must not require approval", action)
		}
	}
}
