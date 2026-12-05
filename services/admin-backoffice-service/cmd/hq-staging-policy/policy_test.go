package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"os"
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

// The pipeline may generate the staging signing key on the server: it is
// created once, never replaced, and its trusted-keys file verifies a policy
// signed with it.
func TestGeneratedSigningKeyIsKeptAndVerifies(t *testing.T) {
	dir := t.TempDir()
	path := dir + "/policy-signing.key"
	created, err := ensureKeyFile(path)
	if err != nil || !created {
		t.Fatal("key not created", created, err)
	}
	first, _ := os.ReadFile(path)
	created, err = ensureKeyFile(path)
	if err != nil || created {
		t.Fatal("existing key replaced or rejected", created, err)
	}
	if again, _ := os.ReadFile(path); string(again) != string(first) {
		t.Fatal("existing key rotated")
	}
	if err := writePublicKeys(path, "staging-key-1", dir+"/keys.json"); err != nil {
		t.Fatal(err)
	}
	if err := writePublicKeys(path, "bad id with spaces", dir+"/bad.json"); err == nil {
		t.Fatal("invalid key id accepted")
	}
	now := time.Now().UTC().Truncate(time.Second)
	out := dir + "/policy.json"
	err = run(Options{ID: "karryam-hq-staging-access", Version: 1, Environment: adminpolicy.Production, ApprovalReference: "STAGING-TEST", KeyID: "staging-key-1", MediaMaxGrantSeconds: 900},
		"NG:LAG:karryam:karryam", "hq-operations", now.Add(-time.Minute).Format(time.RFC3339), now.Add(time.Hour).Format(time.RFC3339), path, "", out)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := adminpolicy.LoadFiles(out, dir+"/keys.json", adminpolicy.Production, now); err != nil {
		t.Fatal("generated key does not verify its policy", err)
	}
	os.WriteFile(dir+"/junk.key", []byte("not a key"), 0o600)
	if _, err := ensureKeyFile(dir + "/junk.key"); err == nil {
		t.Fatal("unreadable existing key accepted")
	}
}
