package adminresources

import (
	"encoding/json"
	"os"
	"strings"
	"testing"

	"cosmicforge/logistics/shared/go/adminowner"
)

func TestReferralOwnerProfileUsesFixedPrivacyMinimizedDictionary(t *testing.T) {
	profile := adminowner.ReferralProfile()
	want := map[string]string{
		"persons": "referral.persons.read", "accounts": "referral.accounts.read",
		"referrals": "referral.referrals.read", "tracks": "referral.tracks.read",
		"rewards": "referral.rewards.read", "fraud-flags": "referral.fraud_flags.read",
		"milestones": "referral.milestones.read", "reconciliation-mismatches": "referral.reconciliation.read",
		"admin-actions": "referral.admin_actions.read",
		"programmes":    "referral.programmes.read", "campaigns": "referral.campaigns.read",
		"campaign-leaderboards": "referral.campaign_leaderboards.read",
		"campaign-performance":  "referral.campaign_performance.read", "campaign-leaderboard-pages": "referral.campaign_leaderboards.read",
	}
	if profile.Owner != Owner || profile.Path != "/internal/referral/v1/admin-owner" || len(profile.Definitions) != len(want) {
		t.Fatalf("unexpected fixed Referral profile: owner=%q path=%q definitions=%d", profile.Owner, profile.Path, len(profile.Definitions))
	}
	for kind, permission := range want {
		definition, ok := profile.Definitions[kind]
		if !ok || definition.Kind != kind || definition.Capability != permission || definition.SourceContract != "referral.admin-resources.v1" {
			t.Fatalf("invalid definition for %q: %+v", kind, definition)
		}
		for _, field := range append(append([]string{}, definition.Dimensions...), definition.References...) {
			lower := strings.ToLower(field)
			for _, forbidden := range []string{"phone", "email", "fingerprint", "referral_code", "evidence", "note", "payload", "bank"} {
				if strings.Contains(lower, forbidden) {
					t.Fatalf("privacy-sensitive field %q exposed by %q", field, kind)
				}
			}
		}
	}
	if Source() == nil {
		t.Fatal("fixed Referral SQL source is unavailable")
	}
}

// Every Referral owner kind must fit the pinned Bridge snapshot caps, read
// from the contract itself so a tighter cap is caught here too.
func TestReferralKindsFitThePinnedSnapshotCaps(t *testing.T) {
	raw, err := os.ReadFile("../../../../admin-backoffice-service/docs/openapi/schemas/OwnerResourcesSnapshot.json")
	if err != nil {
		t.Fatal(err)
	}
	var schema struct {
		Properties struct {
			Items struct {
				Items struct {
					Properties map[string]struct {
						MaxItems int `json:"maxItems"`
					} `json:"properties"`
				} `json:"items"`
			} `json:"items"`
		} `json:"properties"`
	}
	if err := json.Unmarshal(raw, &schema); err != nil {
		t.Fatal(err)
	}
	caps := schema.Properties.Items.Items.Properties
	if caps["dimensions"].MaxItems == 0 || caps["counters"].MaxItems == 0 || caps["references"].MaxItems == 0 {
		t.Fatalf("snapshot caps not found: %+v", caps)
	}
	for kind, d := range adminowner.ReferralProfile().Definitions {
		if len(d.Dimensions) > caps["dimensions"].MaxItems || len(d.Counters) > caps["counters"].MaxItems || len(d.References) > caps["references"].MaxItems {
			t.Errorf("%s: %d dimensions, %d counters, %d references exceed %d/%d/%d", kind, len(d.Dimensions), len(d.Counters), len(d.References), caps["dimensions"].MaxItems, caps["counters"].MaxItems, caps["references"].MaxItems)
		}
	}
}
