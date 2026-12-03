package config

import (
	"strings"
	"testing"
)

func TestSection67DefaultsFollowSpec(t *testing.T) {
	s := loadSection67()
	if s.PricingEngineMode != PricingModeDisabled || s.ProviderCommercialFieldsEnabled {
		t.Fatalf("pricing defaults wrong: %+v", s)
	}
	if !s.MarketplaceWritesDisabled || !s.SponsoredProvisioningDisabled {
		t.Fatal("FEATURE_CORPORATE_MARKETPLACE and FEATURE_PROVIDER_SPONSORED_ACCOUNTS default false (67.9)")
	}
	if !s.Section63ErrorCodes || !s.LogRedactionEnabled {
		t.Fatal("Section 63 codes and log redaction default on")
	}
	if problems := s.validate("production"); len(problems) != 0 {
		t.Fatalf("defaults must validate: %v", problems)
	}
}

func TestProviderCommercialFieldsMustBeFalse(t *testing.T) {
	t.Setenv("PROVIDER_COMMERCIAL_FIELDS_ENABLED", "true")
	problems := loadSection67().validate("development")
	if len(problems) != 1 || !strings.Contains(problems[0], "PROVIDER_COMMERCIAL_FIELDS_ENABLED") {
		t.Fatalf("startup must refuse true: %v", problems)
	}
}

func TestSection67RejectsBadValues(t *testing.T) {
	t.Setenv("PRICING_ENGINE_MODE", "percentage")
	t.Setenv("PUBLIC_BASE_PATH", "/api/v1/corporate-logistics")
	t.Setenv("ASSIGNMENT_RESPONSE_TTL", "2h")
	t.Setenv("LOG_REDACTION_ENABLED", "false")
	problems := strings.Join(loadSection67().validate("production"), "|")
	for _, want := range []string{"PRICING_ENGINE_MODE", "PUBLIC_BASE_PATH", "ASSIGNMENT_RESPONSE_TTL", "LOG_REDACTION_ENABLED"} {
		if !strings.Contains(problems, want) {
			t.Errorf("missing problem for %s in %s", want, problems)
		}
	}
}

func TestSpecAliasesFeedLegacyNames(t *testing.T) {
	t.Setenv("WALLET_ALLOCATION_KILL_SWITCH", "false")
	t.Setenv("FLEET_COMPANY_WALLET_KILL_SWITCH", "")
	t.Setenv("TRIP_RECONCILIATION_INTERVAL", "45s")
	t.Setenv("FLEET_MARKETPLACE_RECONCILE_INTERVAL_SECONDS", "")
	t.Setenv("FEATURE_WAREHOUSE", "true")
	t.Setenv("WAREHOUSES_ENABLED", "")
	if problems := applySection67Aliases(); len(problems) != 0 {
		t.Fatal(problems)
	}
	if getEnvBool("FLEET_COMPANY_WALLET_KILL_SWITCH", true) {
		t.Fatal("spec kill switch name must reach the legacy setting")
	}
	if getEnvInt("FLEET_MARKETPLACE_RECONCILE_INTERVAL_SECONDS", 0) != 45 {
		t.Fatal("spec duration must convert to legacy seconds")
	}
	if !getEnvBool("WAREHOUSES_ENABLED", false) {
		t.Fatal("FEATURE_WAREHOUSE must reach WAREHOUSES_ENABLED")
	}
	t.Setenv("TRIP_RECONCILIATION_INTERVAL", "soon")
	if problems := applySection67Aliases(); len(problems) != 1 {
		t.Fatalf("an unparseable spec duration is a configuration error: %v", problems)
	}
}

func TestRolloutAllowlists(t *testing.T) {
	s := Section67{MarketplaceOrganizationAllowlist: []string{"org_a"}}
	if !s.MarketplaceWritesAllowedFor("org_a") || s.MarketplaceWritesAllowedFor("org_b") {
		t.Fatal("allowlist must admit only listed organizations")
	}
	s.MarketplaceWritesDisabled = true
	if s.MarketplaceWritesAllowedFor("org_a") {
		t.Fatal("feature off closes everyone")
	}
	open := Section67{}
	if !open.MarketplaceWritesAllowedFor("anyone") || !open.OnboardingAllowedFor("anyone") {
		t.Fatal("empty allowlist and feature on admits everyone")
	}
}
