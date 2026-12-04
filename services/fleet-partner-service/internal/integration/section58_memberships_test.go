package integration_test

import (
	"context"
	"fmt"
	"net/http"
	"testing"
	"time"

	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

func (f *rows10Fixture) membershipVersion(t *testing.T, id string) int64 {
	t.Helper()
	var v int64
	if err := f.pool.QueryRow(context.Background(), `SELECT version FROM fleet_partner_organization_provider_memberships WHERE id=$1`, id).Scan(&v); err != nil {
		t.Fatal(err)
	}
	return v
}

// TestSection58_ProviderActivationGatesAndRoute covers 58.2: the
// compliance-clear gate blocks activation, POST /providers/{id}/activate
// runs the same gated activation and is idempotent.
func TestSection58_ProviderActivationGatesAndRoute(t *testing.T) {
	f := newRows10Fixture(t)
	ctx := context.Background()
	membership := f.createProvider(t, "s58.activate@example.com", "+2348031158001")
	restriction := ids.New("rst")
	if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_restrictions(id,organization_id,subject_type,subject_reference,reason_code,source_type,source_reference,severity,created_by)VALUES($1,$2,'PROVIDER',$3,'licence_expired','COMPLIANCE','chk-1','HIGH','test')`, restriction, f.org, membership); err != nil {
		t.Fatal(err)
	}
	if err := f.service.RecordAssociationOutcome(ctx, f.org, membership, true, "corr-s58-consent"); err != nil {
		t.Fatal(err)
	}
	if status := f.membershipStatus(t, membership); status != providermodels.StatusPendingSetup {
		t.Fatalf("restricted provider = %s, want PENDING_SETUP", status)
	}
	gates, ready, err := f.service.EvaluateActivation(ctx, f.org, membership)
	if err != nil || ready || gateNamed(gates, "compliance_clear").Passed || !gateNamed(gates, "service_role_assigned").Passed {
		t.Fatalf("gates = %+v ready=%v err=%v", gates, ready, err)
	}
	code, body := rowsCall(t, f.router, "POST", "/fleet-partner/v1/providers/"+membership+"/activate", nil, nil)
	if code != http.StatusConflict {
		t.Fatalf("activate with a restriction = %d %v, want 409", code, body)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_restrictions SET state='CLEARED' WHERE id=$1`, restriction); err != nil {
		t.Fatal(err)
	}
	code, body = rowsCall(t, f.router, "POST", "/fleet-partner/v1/providers/"+membership+"/activate", nil, nil)
	if code != http.StatusOK || rowsData(t, body)["status"] != providermodels.StatusActive {
		t.Fatalf("activate = %d %v", code, body)
	}
	code, body = rowsCall(t, f.router, "POST", "/fleet-partner/v1/providers/"+membership+"/activate", nil, nil)
	if code != http.StatusOK || rowsData(t, body)["status"] != providermodels.StatusActive {
		t.Fatalf("repeat activate = %d %v (must be idempotent)", code, body)
	}
	if n := rowsCount(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization.provider.activated.v1'`, membership); n != 1 {
		t.Fatalf("activation events = %d, want 1", n)
	}
	// An expired-only capability set leaves no service role in force.
	other := f.createProvider(t, "s58.norole@example.com", "+2348031158002")
	if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_provider_capabilities(id,organization_id,membership_id,service_type,status)VALUES($1,$2,$3,'DISPATCH','EXPIRED')`, ids.New("cap"), f.org, other); err != nil {
		t.Fatal(err)
	}
	gates, _, _ = f.service.EvaluateActivation(ctx, f.org, other)
	if gateNamed(gates, "service_role_assigned").Passed {
		t.Fatal("a provider whose only capability expired has no service role in force")
	}
}

// TestSection58_ProviderTemporaryUnavailability covers TEMPORARILY_UNAVAILABLE:
// set by the company with a reason and end time, refused without a reason,
// and returned to ACTIVE by the worker once the end time passes.
func TestSection58_ProviderTemporaryUnavailability(t *testing.T) {
	f := newRows10Fixture(t)
	ctx := context.Background()
	membership := f.createProvider(t, "s58.away@example.com", "+2348031158003")
	if err := f.service.RecordAssociationOutcome(ctx, f.org, membership, true, "corr-s58-away"); err != nil {
		t.Fatal(err)
	}
	if status := f.membershipStatus(t, membership); status != providermodels.StatusActive {
		t.Fatalf("setup status = %s", status)
	}
	path := "/fleet-partner/v1/providers/" + membership
	ifMatch := func() map[string]string {
		return map[string]string{"If-Match": fmt.Sprint(f.membershipVersion(t, membership))}
	}
	if code, _ := rowsCall(t, f.router, "POST", path+"/unavailable", map[string]any{"reason": ""}, ifMatch()); code != http.StatusBadRequest {
		t.Fatalf("unavailable without a reason = %d, want 400", code)
	}
	until := time.Now().UTC().Add(time.Hour)
	code, body := rowsCall(t, f.router, "POST", path+"/unavailable", map[string]any{"reason": "vehicle in workshop", "until": until}, ifMatch())
	if code != http.StatusOK || f.membershipStatus(t, membership) != providermodels.StatusTemporarilyUnavailable {
		t.Fatalf("unavailable = %d %v", code, body)
	}
	var reason string
	_ = f.pool.QueryRow(ctx, `SELECT unavailable_reason FROM fleet_partner_organization_provider_memberships WHERE id=$1`, membership).Scan(&reason)
	if reason != "vehicle in workshop" {
		t.Fatalf("stored reason = %q", reason)
	}
	// Not yet due: the worker leaves it.
	if _, err := f.service.RunMembershipLifecycle(ctx, 50); err != nil {
		t.Fatal(err)
	}
	if status := f.membershipStatus(t, membership); status != providermodels.StatusTemporarilyUnavailable {
		t.Fatalf("before the end time = %s", status)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_organization_provider_memberships SET unavailable_until=now()-interval '1 minute' WHERE id=$1`, membership); err != nil {
		t.Fatal(err)
	}
	result, err := f.service.RunMembershipLifecycle(ctx, 50)
	if err != nil || result.Restored < 1 || f.membershipStatus(t, membership) != providermodels.StatusActive {
		t.Fatalf("worker after the end time = %+v %v status=%s", result, err, f.membershipStatus(t, membership))
	}
	// Explicit clearing.
	if code, _ := rowsCall(t, f.router, "POST", path+"/unavailable", map[string]any{"reason": "sick"}, ifMatch()); code != http.StatusOK {
		t.Fatal("re-mark unavailable")
	}
	if code, _ := rowsCall(t, f.router, "POST", path+"/available", nil, ifMatch()); code != http.StatusOK || f.membershipStatus(t, membership) != providermodels.StatusActive {
		t.Fatal("clear unavailability")
	}
	if code, _ := rowsCall(t, f.router, "POST", path+"/available", nil, ifMatch()); code != http.StatusConflict {
		t.Fatalf("clearing an ACTIVE provider = %d, want 409", code)
	}
}

// TestSection58_MembershipWorkerExpiresAndRemoves: an invitation past its
// deadline expires the membership, and an ENDING membership with no live
// work is removed.
func TestSection58_MembershipWorkerExpiresAndRemoves(t *testing.T) {
	f := newRows10Fixture(t)
	ctx := context.Background()
	invited := f.createProvider(t, "s58.late@example.com", "+2348031158004")
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_provider_invitations SET expires_at=now()-interval '1 minute' WHERE membership_id=$1`, invited); err != nil {
		t.Fatal(err)
	}
	ending := f.createProvider(t, "s58.leaving@example.com", "+2348031158005")
	if err := f.service.RecordAssociationOutcome(ctx, f.org, ending, true, "corr-s58-leaving"); err != nil {
		t.Fatal(err)
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_organization_provider_memberships SET status='ENDING' WHERE id=$1`, ending); err != nil {
		t.Fatal(err)
	}
	// Section 66 WAL-007: removal also waits for an empty sub-wallet.
	f.wallet.settle("fear_" + ending)
	result, err := f.service.RunMembershipLifecycle(ctx, 50)
	if err != nil {
		t.Fatal(err)
	}
	if f.membershipStatus(t, invited) != providermodels.StatusExpired || f.membershipStatus(t, ending) != providermodels.StatusRemoved {
		t.Fatalf("after worker: invited=%s ending=%s result=%+v", f.membershipStatus(t, invited), f.membershipStatus(t, ending), result)
	}
	var invitationStatus string
	_ = f.pool.QueryRow(ctx, `SELECT status FROM fleet_partner_provider_invitations WHERE membership_id=$1`, invited).Scan(&invitationStatus)
	if invitationStatus != "EXPIRED" {
		t.Fatalf("invitation = %s", invitationStatus)
	}
	if n := rowsCount(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization.provider.membership_expired.v1'`, invited); n != 1 {
		t.Fatalf("membership_expired events = %d", n)
	}
}
