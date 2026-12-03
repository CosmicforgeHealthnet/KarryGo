package audit

import (
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

func TestRedactMasksSensitiveKeys(t *testing.T) {
	redacted := Redact(map[string]any{
		"legal_name":          "Acme Logistics",
		"bank_account_number": "0123456789",
		"api_token":           "secret-value",
		"document_number":     "A1234567",
	})
	if redacted["legal_name"] != "Acme Logistics" {
		t.Fatalf("non-sensitive value altered: %v", redacted["legal_name"])
	}
	for _, key := range []string{"bank_account_number", "api_token", "document_number"} {
		if redacted[key] != "[REDACTED]" {
			t.Fatalf("%s not redacted: %v", key, redacted[key])
		}
	}
}

func TestEntryFromTenant(t *testing.T) {
	entry := EntryFromTenant(tenant.Context{
		OrganizationID: "org_1",
		ActorType:      tenant.ActorTypeOrganizationUser,
		ActorID:        "usr_1",
		RequestID:      "req_1",
		CorrelationID:  "cor_1",
	}, "organization.suspend", "organization", "org_1")

	if entry.OrganizationID != "org_1" || entry.ActorID != "usr_1" ||
		entry.RequestID != "req_1" || entry.CorrelationID != "cor_1" {
		t.Fatalf("entry = %+v", entry)
	}
}

func TestPermissionSetHashIsOrderIndependent(t *testing.T) {
	a := PermissionSetHash([]string{"b", "a"})
	if a != PermissionSetHash([]string{"a", "b"}) || a == PermissionSetHash([]string{"a"}) {
		t.Fatal("permission set hash must depend on the set, not its order")
	}
}

func TestHashVersion2CoversOutcomeAndNetworkHashes(t *testing.T) {
	base := chainedFields{id: "aud_1", organizationID: "org", actorType: "x", actorID: "y", action: "a", resourceType: "r", resourceID: "1", outcome: "SUCCESS"}
	changed := base
	changed.outcome = "DENIED"
	key := []byte("k")
	if computeEntryHashVersion(2, key, "p", "", base) == computeEntryHashVersion(2, key, "p", "", changed) {
		t.Fatal("v2 hash ignores outcome")
	}
	if computeEntryHashVersion(1, key, "p", "", base) != computeEntryHashVersion(1, key, "p", "", changed) {
		t.Fatal("v1 hash must not change with the new fields")
	}
	ip := base
	ip.ipHash = "h"
	if computeEntryHashVersion(2, key, "p", "", base) == computeEntryHashVersion(2, key, "p", "", ip) {
		t.Fatal("v2 hash ignores ip hash")
	}
}
