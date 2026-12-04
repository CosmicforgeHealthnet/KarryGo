package integration_test

import (
	"context"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// TestX2AuditCapturePolicyNoneSuppressesNetworkMetadata covers spec 64.6:
// under the default policy (FULL, also when the organization never saved
// settings) an audit row keeps its IP / user-agent hashes and network
// metadata; once the organization sets AuditCapturePolicy=NONE the same
// write keeps actor, action and resource but no network evidence, whether
// the hashes came from the entry or from the request's tenant context.
func TestX2AuditCapturePolicyNoneSuppressesNetworkMetadata(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "Capture Co", "RC-X2-CAPTURE-1")
	recorder := audit.NewRecorder()

	write := func(resourceID string) {
		t.Helper()
		tctx := tenant.Into(ctx, tenant.Context{OrganizationID: org.ID, ActorType: tenant.ActorTypeOrganizationUser,
			ActorID: "usr_capture", IPHash: "ctx-ip-hash", UAHash: "ctx-ua-hash"})
		// One entry relies on the tenant context, one carries its own values.
		if err := recorder.Record(tctx, pool, audit.Entry{OrganizationID: org.ID, ActorType: "ORGANIZATION_USER",
			ActorID: "usr_capture", Action: "x2.capture.ctx", ResourceType: "thing", ResourceID: resourceID}); err != nil {
			t.Fatal(err)
		}
		if err := recorder.Record(ctx, pool, audit.Entry{OrganizationID: org.ID, ActorType: "ORGANIZATION_USER",
			ActorID: "usr_capture", Action: "x2.capture.entry", ResourceType: "thing", ResourceID: resourceID,
			IPHash: "entry-ip", UAHash: "entry-ua", NetworkMeta: map[string]string{"sourceIp": "10.0.0.1", "deviceId": "dev-1"}}); err != nil {
			t.Fatal(err)
		}
	}
	count := func(resourceID, where string) int {
		t.Helper()
		var n int
		if err := pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE organization_id=$1 AND resource_id=$2 AND `+where,
			org.ID, resourceID).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}

	// Default: no settings row means FULL.
	write("default")
	if got := count("default", "ip_hash IS NOT NULL AND ua_hash IS NOT NULL"); got != 2 {
		t.Fatalf("default policy rows with hashes = %d, want 2", got)
	}
	if got := count("default", "network_meta ? 'sourceIp'"); got != 1 {
		t.Fatalf("default policy rows with network meta = %d, want 1", got)
	}

	// Explicit FULL keeps them too.
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_security_settings(organization_id, audit_capture_policy) VALUES($1,'FULL')`, org.ID); err != nil {
		t.Fatal(err)
	}
	write("full")
	if got := count("full", "ip_hash IS NOT NULL AND ua_hash IS NOT NULL"); got != 2 {
		t.Fatalf("FULL rows with hashes = %d, want 2", got)
	}

	// NONE suppresses every piece of network evidence.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_security_settings SET audit_capture_policy='NONE' WHERE organization_id=$1`, org.ID); err != nil {
		t.Fatal(err)
	}
	write("none")
	if got := count("none", "true"); got != 2 {
		t.Fatalf("NONE rows = %d, want 2 (the audit itself must still be written)", got)
	}
	if got := count("none", "(ip_hash IS NOT NULL OR ua_hash IS NOT NULL OR (network_meta IS NOT NULL AND network_meta <> 'null'::jsonb AND network_meta <> '{}'::jsonb))"); got != 0 {
		t.Fatalf("NONE rows still carrying network metadata = %d", got)
	}
}
