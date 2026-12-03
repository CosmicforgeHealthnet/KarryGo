package integration_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/accesscontrol"
	crmhttp "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/http"
	crmmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
	crmusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/idempotency"
)

// W4 (Section 59): POST /contracts/{id}/amendments proposes a new immutable
// version of an ACTIVE contract; activation follows the activation rules.

// w4Approvals stands in for the WP9 approval framework: every request opens
// an approval, and RequireApproved fails until the test approves it.
type w4Approvals struct {
	approved bool
	payloads []map[string]any
}

func (a *w4Approvals) Request(_ context.Context, in crmusecases.ApprovalRequestInput) (string, error) {
	a.payloads = append(a.payloads, in.Payload)
	return "apr_" + in.ResourceID, nil
}

func (a *w4Approvals) RequireApproved(_ context.Context, _, _ string, payload map[string]any) error {
	if !a.approved {
		return errors.New("approval pending")
	}
	last := a.payloads[len(a.payloads)-1]
	if last["contentFingerprint"] != payload["contentFingerprint"] {
		return errors.New("payload drifted")
	}
	return nil
}

// w4CRMService is the fixture's service with an outbox publisher and an
// optional approval port.
func w4CRMService(f *crmFixture, approvals crmusecases.ApprovalPort) *crmusecases.Service {
	return crmusecases.NewService(crmusecases.Options{Pool: f.pool, Repository: f.repo, Metrics: observability.NewMetrics(),
		Flags: allCRMFlagsOn(), Approvals: approvals, Events: events.NewDomainPublisher(events.NewOutboxRepository(f.pool)),
		TokenSecret: []byte("crm-token-secret-for-integration-tests"), ContactSecret: []byte("crm-contact-secret-for-integration-tests"), TokenTTL: time.Hour})
}

func w4ActiveContract(t *testing.T, f *crmFixture, svc *crmusecases.Service, name string) crmmodels.Contract {
	t.Helper()
	ctx := context.Background()
	customer := f.activeCustomer(t, name)
	contract, err := svc.CreateContract(ctx, f.tenant, crmusecases.CreateContractInput{
		CustomerID: customer.ID, EffectiveFrom: time.Now().UTC().Add(-48 * time.Hour),
		CommercialSnapshot: crmmodels.JSONMap{"currency": "NGN", "monthlyMinorUnits": 5000000},
		TerminationTerms:   crmmodels.JSONMap{"noticeDays": 30},
		IdempotencyKey:     "w4-contract-" + name,
	})
	if err != nil {
		t.Fatal(err)
	}
	submitted, err := svc.SubmitContract(ctx, f.tenant, contract.ID, contract.Version, "w4-submit-"+name, "", "")
	if err != nil {
		t.Fatal(err)
	}
	active, _, err := svc.ActivateContract(ctx, f.tenant, contract.ID, crmusecases.ActivateContractInput{
		ExpectedVersion: submitted.Version, IdempotencyKey: "w4-activate-" + name})
	if err != nil {
		t.Fatal(err)
	}
	return active
}

func TestW4ContractAmendment_CreateAndActivateNewVersion(t *testing.T) {
	f := newCRMFixture(t, allCRMFlagsOn())
	f.service = w4CRMService(f, nil)
	ctx := context.Background()
	contract := w4ActiveContract(t, f, f.service, "Amend Ltd")
	firstVersion := contract.ActiveVersionID
	effective := time.Now().UTC().Add(24 * time.Hour).Truncate(time.Second)

	// Rules: reason, expected version, effective dates, active contract, tenant.
	base := crmusecases.CreateContractAmendmentInput{EffectiveFrom: effective, Reason: "Rate review",
		CommercialSnapshot: crmmodels.JSONMap{"currency": "NGN", "monthlyMinorUnits": 5500000},
		ExpectedVersion:    contract.Version, IdempotencyKey: "w4-amend-1"}
	noReason := base
	noReason.Reason, noReason.IdempotencyKey = " ", "w4-amend-x1"
	if _, err := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, noReason); err == nil {
		t.Fatal("amendment without a reason accepted")
	}
	stale := base
	stale.ExpectedVersion, stale.IdempotencyKey = contract.Version-1, "w4-amend-x2"
	if crmErrorCode(func() error { _, e := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, stale); return e }()) != "contract_version_conflict" {
		t.Fatal("stale expected version accepted")
	}
	early := base
	early.EffectiveFrom, early.IdempotencyKey = contract.EffectiveFrom.Add(-time.Hour), "w4-amend-x3"
	if _, err := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, early); err == nil {
		t.Fatal("amendment effective before the version it amends accepted")
	}
	backwards := base
	end := effective.Add(-time.Minute)
	backwards.EffectiveTo, backwards.IdempotencyKey = &end, "w4-amend-x4"
	if _, err := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, backwards); err == nil {
		t.Fatal("effectiveTo before effectiveFrom accepted")
	}
	foreign := base
	foreign.IdempotencyKey = "w4-amend-x5"
	if crmErrorCode(func() error { _, e := f.service.CreateContractAmendment(ctx, f.other, contract.ID, foreign); return e }()) != "contract_not_found" {
		t.Fatal("cross-tenant amendment not refused as not found")
	}

	amendment, err := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, base)
	if err != nil {
		t.Fatalf("create amendment: %v", err)
	}
	if amendment.Status != crmmodels.AmendmentApproved || amendment.ProposedVersionNumber != 2 || amendment.BaseVersionID != firstVersion {
		t.Fatalf("amendment = %+v", amendment)
	}
	// Content not supplied is carried over from the version in force.
	if amendment.TerminationTerms["noticeDays"] == nil {
		t.Fatalf("termination terms not carried over: %v", amendment.TerminationTerms)
	}
	// Retry with the same key returns the same amendment.
	again, err := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, base)
	if err != nil || again.ID != amendment.ID {
		t.Fatalf("idempotent retry: %v %v", again.ID, err)
	}
	if n := rowsOutboxCount(t, f.pool, contract.ID, "organization.contract.amendment_created.v1"); n != 1 {
		t.Fatalf("amendment_created events = %d", n)
	}
	// The proposed content is immutable in the database.
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_contract_amendments SET reason='edited' WHERE id=$1`, amendment.ID); err == nil {
		t.Fatal("amendment content was editable")
	}

	// Activation: stale contract version refused; then a new immutable version.
	if _, _, err := f.service.ActivateContractAmendment(ctx, f.tenant, contract.ID, amendment.ID,
		crmusecases.ActivateContractAmendmentInput{ExpectedVersion: contract.Version + 3, IdempotencyKey: "w4-act-x"}); err == nil {
		t.Fatal("stale activation accepted")
	}
	amended, version, err := f.service.ActivateContractAmendment(ctx, f.tenant, contract.ID, amendment.ID,
		crmusecases.ActivateContractAmendmentInput{ExpectedVersion: contract.Version, IdempotencyKey: "w4-act-1", SignatoryReferences: []string{"sig_amend"}})
	if err != nil {
		t.Fatalf("activate amendment: %v", err)
	}
	if version.VersionNumber != 2 || amended.ActiveVersionID != version.ID || amended.CurrentVersion != 2 ||
		!amended.EffectiveFrom.Equal(effective) || amended.CommercialSnapshot["monthlyMinorUnits"] != float64(5500000) {
		t.Fatalf("amended contract %+v version %+v", amended, version)
	}
	// Replay returns the same version; the earlier version is untouched.
	_, replay, err := f.service.ActivateContractAmendment(ctx, f.tenant, contract.ID, amendment.ID,
		crmusecases.ActivateContractAmendmentInput{ExpectedVersion: amended.Version, IdempotencyKey: "w4-act-1"})
	if err != nil || replay.ID != version.ID {
		t.Fatalf("activation replay: %v %v", replay.ID, err)
	}
	original, err := f.service.ContractVersion(ctx, f.tenant, contract.ID, firstVersion)
	if err != nil || original.VersionNumber != 1 || original.CommercialSnapshot["monthlyMinorUnits"] != float64(5000000) {
		t.Fatalf("original version changed: %+v %v", original, err)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_contract_versions WHERE contract_id=$1`, contract.ID); n != 2 {
		t.Fatalf("contract versions = %d", n)
	}

	// A newer amendment supersedes an open one; the superseded one cannot be activated.
	second, err := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, crmusecases.CreateContractAmendmentInput{
		EffectiveFrom: effective.Add(24 * time.Hour), Reason: "Scope change", ExpectedVersion: amended.Version,
		ServiceScope: crmmodels.JSONMap{"lanes": []any{"LOS-ABV"}}, IdempotencyKey: "w4-amend-2"})
	if err != nil {
		t.Fatal(err)
	}
	third, err := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, crmusecases.CreateContractAmendmentInput{
		EffectiveFrom: effective.Add(48 * time.Hour), Reason: "Scope change v2", ExpectedVersion: amended.Version,
		ServiceScope: crmmodels.JSONMap{"lanes": []any{"LOS-PHC"}}, IdempotencyKey: "w4-amend-3"})
	if err != nil {
		t.Fatal(err)
	}
	if third.ProposedVersionNumber != 3 {
		t.Fatalf("third proposed version = %d", third.ProposedVersionNumber)
	}
	if _, _, err := f.service.ActivateContractAmendment(ctx, f.tenant, contract.ID, second.ID,
		crmusecases.ActivateContractAmendmentInput{ExpectedVersion: amended.Version, IdempotencyKey: "w4-act-2"}); err == nil {
		t.Fatal("a superseded amendment was activated")
	}

	// A suspended contract cannot be amended.
	suspended, err := f.service.SuspendContract(ctx, f.tenant, contract.ID, crmusecases.ContractLifecycleInput{
		ReasonCode: "billing_dispute", ExpectedVersion: amended.Version, IdempotencyKey: "w4-suspend"})
	if err != nil {
		t.Fatal(err)
	}
	if crmErrorCode(func() error {
		_, e := f.service.CreateContractAmendment(ctx, f.tenant, contract.ID, crmusecases.CreateContractAmendmentInput{
			EffectiveFrom: effective.Add(72 * time.Hour), Reason: "x", ExpectedVersion: suspended.Version, IdempotencyKey: "w4-amend-4"})
		return e
	}()) != "contract_not_active" {
		t.Fatal("suspended contract amended")
	}
}

func TestW4ContractAmendment_ApprovalGatesActivation(t *testing.T) {
	f := newCRMFixture(t, allCRMFlagsOn())
	ctx := context.Background()
	approvals := &w4Approvals{}
	svc := w4CRMService(f, approvals)
	// The contract is brought into force without an approval policy; the
	// amendment is raised where the policy requires one.
	contract := w4ActiveContract(t, f, f.service, "Approval Amend Ltd")

	amendment, err := svc.CreateContractAmendment(ctx, f.tenant, contract.ID, crmusecases.CreateContractAmendmentInput{
		EffectiveFrom: time.Now().UTC().Add(time.Hour), Reason: "Fuel surcharge", ExpectedVersion: contract.Version,
		CommercialSnapshot: crmmodels.JSONMap{"currency": "NGN", "monthlyMinorUnits": 6000000}, IdempotencyKey: "w4-apr-1"})
	if err != nil {
		t.Fatal(err)
	}
	if amendment.Status != crmmodels.AmendmentAwaitingApproval || amendment.ApprovalRequestID == "" {
		t.Fatalf("amendment should await approval: %+v", amendment)
	}
	if _, _, err := svc.ActivateContractAmendment(ctx, f.tenant, contract.ID, amendment.ID,
		crmusecases.ActivateContractAmendmentInput{ExpectedVersion: contract.Version, IdempotencyKey: "w4-apr-act"}); err == nil {
		t.Fatal("unapproved amendment activated")
	}
	approvals.approved = true
	if _, version, err := svc.ActivateContractAmendment(ctx, f.tenant, contract.ID, amendment.ID,
		crmusecases.ActivateContractAmendmentInput{ExpectedVersion: contract.Version, IdempotencyKey: "w4-apr-act"}); err != nil || version.ApprovalRequestID != amendment.ApprovalRequestID {
		t.Fatalf("approved activation: %v %+v", err, version)
	}
}

func TestW4ContractAmendment_HTTP(t *testing.T) {
	f := newCRMFixture(t, allCRMFlagsOn())
	contract := w4ActiveContract(t, f, f.service, "HTTP Amend Ltd")
	owner := rowsActor{Org: f.tenant.OrganizationID, Member: seedApprovalMember(t, f.pool, f.tenant.OrganizationID, "rol_system_owner", "w4c-owner")}
	noRole := rowsActor{Org: f.tenant.OrganizationID, Member: seedApprovalMember(t, f.pool, f.tenant.OrganizationID, "", "w4c-norole")}
	router := rowsRouter(t, f.pool, func(g *gin.RouterGroup, a *accesscontrol.Authorizer, _ *idempotency.Store) {
		crmhttp.NewHandler(f.service, a).RegisterTenantRoutes(g)
	})
	path := "/fleet-partner/v1/contracts/" + contract.ID + "/amendments"
	body := map[string]any{"effectiveFrom": time.Now().UTC().Add(time.Hour).Format(time.RFC3339), "reason": "Annual rate review",
		"expectedVersion": contract.Version, "commercialSnapshot": map[string]any{"currency": "NGN", "monthlyMinorUnits": 5100000}}
	rowsExpect(t, rowsDo(t, router, noRole, "POST", path, body, nil), 403, "no permission")
	rowsExpect(t, rowsDo(t, router, owner, "POST", path, body, map[string]string{"Idempotency-Key": ""}), 400, "missing idempotency key")
	created := rowsExpect(t, rowsDo(t, router, owner, "POST", path, body, map[string]string{"Idempotency-Key": "w4-http-amend"}), 201, "create").Object(t)
	if created["status"] != "APPROVED" || created["proposedVersionNumber"] != float64(2) {
		t.Fatalf("created amendment = %v", created)
	}
	replay := rowsExpect(t, rowsDo(t, router, owner, "POST", path, body, map[string]string{"Idempotency-Key": "w4-http-amend"}), 201, "replay").Object(t)
	if replay["id"] != created["id"] {
		t.Fatalf("replay created a second amendment")
	}
	activated := rowsExpect(t, rowsDo(t, router, owner, "POST", path+"/"+created["id"].(string)+"/activate",
		map[string]any{"expectedVersion": contract.Version}, nil), 200, "activate").Object(t)
	if activated["activeVersion"].(map[string]any)["versionNumber"] != float64(2) {
		t.Fatalf("activation = %v", activated)
	}
}
