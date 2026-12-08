package app

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/admininvestigations"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/adminresources"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/admincontext"
	contextfixture "cosmicforge/logistics/shared/go/admincontext/testfixture"
	fixture "cosmicforge/logistics/shared/go/adminowner/testfixture"
	"cosmicforge/logistics/shared/go/adminpolicy"
	policyfixture "cosmicforge/logistics/shared/go/adminpolicy/testfixture"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

type membershipEnv struct {
	t      *testing.T
	db     *pgxpool.Pool
	svc    *admincommand.Service
	actor  adminpolicy.Actor
	scope  adminpolicy.Scope
	issuer *contextfixture.Fixture
	store  *admincontext.Store
	org    string
}

func (e *membershipEnv) exec(sql string, args ...any) {
	e.t.Helper()
	if _, err := e.db.Exec(context.Background(), sql, args...); err != nil {
		e.t.Fatal(sql, err)
	}
}

func (e *membershipEnv) importContext(kind, ref string) {
	e.t.Helper()
	ctx := context.Background()
	tx, err := e.db.Begin(ctx)
	if err != nil {
		e.t.Fatal(err)
	}
	binding, err := adminresources.Source().Binding(ctx, tx, kind, ref)
	tx.Rollback(ctx)
	if err != nil {
		e.t.Fatal(err)
	}
	a := e.issuer.Approval("ctx-"+ref, kind, ref, e.svc.Spec.Capability, binding, e.scope)
	a.Capabilities = []string{e.svc.Spec.Capability, e.svc.Spec.ReadCapability}
	if err := e.store.Import(ctx, e.issuer.Sign(e.t, a), time.Now()); err != nil {
		e.t.Fatal(err)
	}
}

func (e *membershipEnv) command(kind, id, action string, expected int64, approver string) admincommand.Command {
	c := admincommand.Command{ContractVersion: e.svc.Spec.Contract, OperationID: uuid.NewString(), SubjectKind: kind, SubjectID: id, Action: action, ExpectedVersion: expected, IdempotencyKey: uuid.NewString(), ReasonCode: "HQ_REVIEW", Params: map[string]string{}, RequestedAt: time.Now().UTC().Add(-time.Second)}
	if action == "SUSPEND_MEMBERSHIP" {
		c.Params["reason"] = "CONDUCT"
	}
	if approver != "" {
		c.Approval = &admincommand.Approval{ApprovalID: uuid.NewString(), ApproverRef: approver, IntentDigest: c.IntentDigest(e.actor.Staff, "case-1", e.scope), ApprovedAt: time.Now().UTC().Add(-time.Second)}
	}
	return c
}

func (e *membershipEnv) run(c admincommand.Command) (admincommand.Receipt, error) {
	return e.svc.Execute(context.Background(), e.actor, "case-1", e.scope, c)
}

func setupMembershipCommands(t *testing.T) *membershipEnv {
	t.Helper()
	db := fixture.Database(t, "../../migrations")
	cfg := config.Config{HTTPClientTimeout: time.Second, SessionSecret: []byte("unit-session"), OTPSecret: []byte("unit-otp"), ContactSecret: []byte("unit-contact"), AccessTokenSecret: []byte("unit-access")}
	components := BuildComponents(cfg, db, nil, observability.NewMetrics())
	executor := AdminCommandExecutor(components.Organizations, components.Exports, MembershipServices{Staff: components.Staff, Providers: components.Providers})
	if executor.Memberships == nil {
		t.Fatal("membership lifecycle not wired")
	}
	suffix := strings.ReplaceAll(uuid.NewString(), "-", "")
	e := &membershipEnv{t: t, db: db, org: "org_" + suffix}
	e.exec(`INSERT INTO fleet_partner_organizations(id,legal_name,registration_number,country_code,timezone,default_currency,status,created_at,updated_at)VALUES($1,'Membership Co',$2,'NG','Africa/Lagos','NGN','ACTIVE',now(),now())`, e.org, "RC-MEM-"+suffix)
	spec := admininvestigations.Spec()
	e.scope = adminpolicy.Scope{Product: "karryam", Market: "M1", Zone: "Z1", Organization: e.org, Tenant: e.org}
	p := policyfixture.New(t, e.scope, spec.Owner, spec.Capability, spec.Contract)
	read := p.Document.Rules[0]
	read.Capability, read.Permission = spec.ReadCapability, spec.ReadCapability
	p.Document.Rules = append(p.Document.Rules, read)
	p.Sign(t)
	e.issuer = contextfixture.New(t, spec.Owner)
	e.store = &admincontext.Store{DB: db, Reader: adminresources.Source(), Authority: e.issuer.Authority}
	e.actor = adminpolicy.Actor{Product: "karryam", Staff: "staff-a", Roles: []string{"hq_staff"}, Permissions: []string{spec.Capability, spec.ReadCapability}, Markets: []string{"M1"}, Zones: []string{"Z1"}, Organizations: []string{e.org}, Tenants: []string{e.org}}
	e.svc = &admincommand.Service{Spec: spec, DB: db, Policy: p.Engine, Contexts: e.store, Executor: executor, WriteEnabled: true, ReadEnabled: true}
	return e
}

// SUSPEND_MEMBERSHIP / REINSTATE_MEMBERSHIP on organization staff run Fleet's
// own staff state machine (history, session revocation, audit, outbox),
// fenced on the row's own version, with the HQ approver on the owner ledger.
func TestPostgresFleetStaffMembershipSuspendReinstateThroughOwnStateMachine(t *testing.T) {
	e := setupMembershipCommands(t)
	ctx := context.Background()
	ownerIdentity, memberIdentity, owner, member := "cid_"+uuid.NewString(), "cid_"+uuid.NewString(), "usr_"+uuid.NewString(), "usr_"+uuid.NewString()
	e.exec(`INSERT INTO fleet_partner_corporate_identities(id,email_normalized,email_display,phone_e164,phone_display,status)VALUES($1,$2,$2,'+2348000000001','+2348000000001','ACTIVE'),($3,$4,$4,'+2348000000002','+2348000000002','ACTIVE')`, ownerIdentity, ownerIdentity+"@example.test", memberIdentity, memberIdentity+"@example.test")
	e.exec(`INSERT INTO fleet_partner_organization_users(id,organization_id,identity_id,full_name,status,is_owner)VALUES($1,$2,$3,'Owner','ACTIVE',true),($4,$2,$5,'Member','ACTIVE',false)`, owner, e.org, ownerIdentity, member, memberIdentity)
	e.importContext("organization-staff", member)
	e.importContext("organization-staff", owner)

	if _, err := e.run(e.command("organization-staff", member, "SUSPEND_MEMBERSHIP", 1, "")); !errors.Is(err, admincommand.ErrInvalid) {
		t.Fatal("suspension without HQ approval", err)
	}
	if _, err := e.run(e.command("organization-staff", member, "SUSPEND_MEMBERSHIP", 7, "staff-b")); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatal("stale version accepted", err)
	}
	receipt, err := e.run(e.command("organization-staff", member, "SUSPEND_MEMBERSHIP", 1, "staff-b"))
	if err != nil || receipt.PriorState != "ACTIVE" || receipt.ResultingState != "SUSPENDED" || receipt.Outcome != "STAFF_SUSPENDED_CONDUCT" || receipt.RecordedVersion != 2 {
		t.Fatal("suspend", err, receipt)
	}
	var status, approver string
	var audits, events int
	e.db.QueryRow(ctx, `SELECT status FROM fleet_partner_organization_users WHERE id=$1`, member).Scan(&status)
	e.db.QueryRow(ctx, `SELECT approver_ref FROM admin_owner_command_decisions WHERE decision_id=$1`, receipt.DecisionID).Scan(&approver)
	e.db.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1 AND action='staff.status_changed'`, member).Scan(&audits)
	if status != "SUSPENDED" || approver != "staff-b" || audits != 1 {
		t.Fatal("effect", status, approver, audits)
	}
	if err := e.db.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization_user.suspended.v1'`, member).Scan(&events); err != nil || events != 1 {
		t.Fatal("outbox event", events, err)
	}
	if _, err := e.run(e.command("organization-staff", member, "SUSPEND_MEMBERSHIP", 2, "staff-b")); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("double suspension", err)
	}
	receipt, err = e.run(e.command("organization-staff", member, "REINSTATE_MEMBERSHIP", 2, "staff-c"))
	if err != nil || receipt.ResultingState != "ACTIVE" || receipt.Outcome != "STAFF_REINSTATED" {
		t.Fatal("reinstate", err, receipt)
	}
	// The last active owner is protected by Fleet's own rule.
	if _, err := e.run(e.command("organization-staff", owner, "SUSPEND_MEMBERSHIP", 1, "staff-b")); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatal("suspended the last owner", err)
	}
}

// A provider membership moves through Fleet's provider-membership state
// machine and its append-only history.
func TestPostgresFleetProviderMembershipSuspendReinstate(t *testing.T) {
	e := setupMembershipCommands(t)
	ctx := context.Background()
	membership := "mem_" + uuid.NewString()
	e.exec(`INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH',$3,'EXISTING_PROVIDER_LINKED','ACTIVE')`, membership, e.org, "pro_"+uuid.NewString())
	e.importContext("provider-memberships", membership)
	receipt, err := e.run(e.command("provider-memberships", membership, "SUSPEND_MEMBERSHIP", 1, "staff-b"))
	if err != nil || receipt.ResultingState != "SUSPENDED" || receipt.Outcome != "MEMBERSHIP_SUSPENDED_CONDUCT" {
		t.Fatal("suspend", err, receipt)
	}
	var history int
	e.db.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_provider_membership_history WHERE membership_id=$1 AND to_status='SUSPENDED' AND actor_id='admin-backoffice-service:staff-a'`, membership).Scan(&history)
	if history != 1 {
		t.Fatal("membership history", history)
	}
	if receipt, err = e.run(e.command("provider-memberships", membership, "REINSTATE_MEMBERSHIP", 2, "staff-b")); err != nil || receipt.ResultingState != "ACTIVE" {
		t.Fatal("reinstate", err, receipt)
	}
	tx, err := e.db.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	if v, s, err := e.svc.Executor.Current(ctx, tx, "provider-memberships", membership); err != nil || v != 3 || s != "ACTIVE" {
		t.Fatal("current", v, s, err)
	}
}
