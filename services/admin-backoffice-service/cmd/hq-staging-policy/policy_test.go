package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"testing"
	"time"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/bridge"
	"cosmicforge/logistics/shared/go/adminpolicy"
)

// The staging policy switches on every capability the Bridge authorizes
// through a signed policy, and only HQ permissions decide who may use one.
func TestStagingPolicyEnablesEveryCapabilityAndRolesDoNotDecide(t *testing.T) {
	now := time.Now().UTC().Truncate(time.Second)
	scope := adminpolicy.Scope{Product: "karryam", Market: "NG", Zone: "LAG", Organization: "karryam", Tenant: "karryam"}
	doc, err := Build(Options{ID: "karryam-hq-staging-access", Version: 1, Environment: adminpolicy.TestOnly, ApprovalReference: "STAGING-TEST", EffectiveAt: now.Add(-time.Minute), ExpiresAt: now.Add(time.Hour), Scopes: []adminpolicy.Scope{scope}, Purposes: []string{"hq-operations"}, MediaMaxGrantSeconds: 900})
	if err != nil {
		t.Fatal(err)
	}
	pub, key, _ := ed25519.GenerateKey(rand.Reader)
	raw, _ := json.Marshal(doc)
	envelope, _ := json.Marshal(adminpolicy.Envelope{Document: raw, KeyID: "staging-test", Signature: base64.RawURLEncoding.EncodeToString(ed25519.Sign(key, append([]byte(adminpolicy.SigningDomain), raw...)))})
	if len(envelope) > adminpolicy.MaxDocumentBytes {
		t.Fatal("staging policy larger than the policy bound", len(envelope))
	}
	engine, err := adminpolicy.Verify(envelope, map[string]ed25519.PublicKey{"staging-test": pub}, adminpolicy.TestOnly, now)
	if err != nil {
		t.Fatal("staging policy rejected", err)
	}
	bindings, err := bridge.PolicyBindings()
	if err != nil {
		t.Fatal(err)
	}
	if len(bindings) == 0 || len(bindings) != len(doc.Rules) {
		t.Fatal("not every capability enabled", len(bindings), len(doc.Rules))
	}
	for _, b := range bindings {
		rule, err := engine.Rule(b.Capability, now)
		if err != nil || rule.Owner != b.Owner || rule.SourceContract != b.SourceContract {
			t.Fatal("capability not enabled as the Bridge checks it", b, err)
		}
		staff := adminpolicy.Actor{Product: "karryam", Staff: "hq-staff-1", Roles: []string{"hq_staff"}, Permissions: []string{b.Capability}, Markets: []string{"NG"}, Zones: []string{"LAG"}, Organizations: []string{"karryam"}, Tenants: []string{"karryam"}}
		if err := engine.AuthorizeDelegation(staff, b.Capability, "hq-operations", scope, now); err != nil {
			t.Fatal("HQ permission refused", b.Capability, err)
		}
		staff.Roles = []string{"anything"}
		if err := engine.AuthorizeDelegation(staff, b.Capability, "hq-operations", scope, now); err != nil {
			t.Fatal("a role decided", b.Capability, err)
		}
		staff.Permissions = []string{"bridge.health.read"}
		if b.Capability != "bridge.health.read" && engine.AuthorizeDelegation(staff, b.Capability, "hq-operations", scope, now) == nil {
			t.Fatal("authorized without the HQ permission", b.Capability)
		}
	}
	if _, err := Build(Options{ApprovalReference: "x"}); err == nil {
		t.Fatal("policy built without scopes or purposes")
	}
}
