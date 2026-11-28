package integration_test

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	eligibilityusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/eligibility/usecases"
	orgrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/repositories"
	orgusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// An approved, active company's verification projection is only ever written
// when Verification's decision changes. Without a periodic re-confirmation the
// projection aged past the eligibility source age and every provider or
// vehicle link was refused as stale about 15 minutes after approval. The
// reconciler now re-confirms approved companies, and applies a changed
// decision it finds.
func TestApprovedVerificationProjectionIsRefreshed(t *testing.T) {
	router, h := buildOnboardingRouter(t)
	ctx := context.Background()
	owner := onboardingLogin(t, router, h, "refresh-owner@example.com", "+2348012345652")
	company := map[string]any{"legalName": "Refresh Logistics", "registrationNumber": "RC-REFRESH", "organizationType": "PRIVATE_LIMITED", "countryCode": "NG", "timezone": "Africa/Lagos", "defaultCurrency": "NGN", "ownerName": "Refresh Owner"}
	code, body := onboardCall(t, router, owner, "POST", "/organizations", company, 0)
	if code != 201 {
		t.Fatal(body)
	}
	orgID := documentData(t, body)["organizationId"].(string)
	submission := "vrq_ref_" + orgID
	for _, statement := range []string{
		`UPDATE fleet_partner_organizations SET status='ACTIVE' WHERE id=$1`,
		`INSERT INTO fleet_partner_organization_verification_requests(id,organization_id,submission_version,submission_snapshot,status,source_version,synced_at,submitted_by)
		 VALUES('vrq_ref_'||$1,$1,1,'{}','APPROVED',3,now() - interval '20 minutes','tester')`,
	} {
		if _, err := h.pool.Exec(ctx, statement, orgID); err != nil {
			t.Fatal(err)
		}
	}
	verification := &fakeVerification{}
	service := orgusecases.NewService(orgusecases.Options{
		Pool: h.pool, Organizations: orgrepos.NewOrganizationRepository(h.pool), Onboarding: orgrepos.NewOnboardingRepository(h.pool),
		Branches: orgrepos.NewBranchRepository(h.pool), Settings: orgrepos.NewSettingsRepository(h.pool),
		Contracts:        platformclients.ContractSet{Verification: verification, Wallet: platformclients.UnconfiguredWallet{Service: "payment-wallet-service"}},
		Eligibility:      eligibilityusecases.Build(config.Config{}, h.pool, nil),
		WalletGateWaived: true,
		Events:           events.NewDomainPublisher(events.NewOutboxRepository(h.pool)),
	})
	state := func() (org, status string, version int64, syncedAgo time.Duration) {
		t.Helper()
		var synced time.Time
		if err := h.pool.QueryRow(ctx, `SELECT o.status, v.status, v.source_version, v.synced_at FROM fleet_partner_organizations o
			JOIN fleet_partner_organization_verification_requests v ON v.organization_id=o.id WHERE o.id=$1`, orgID).
			Scan(&org, &status, &version, &synced); err != nil {
			t.Fatal(err)
		}
		return org, status, version, time.Since(synced)
	}

	// Verification still holds the same decision: only the sync time moves.
	verification.set("VERIFIED", 3)
	if _, err := service.ReconcileVerifications(ctx, 100); err != nil {
		t.Fatal(err)
	}
	if org, status, version, ago := state(); org != "ACTIVE" || status != "APPROVED" || version != 3 || ago > time.Minute {
		t.Fatalf("unchanged decision not re-confirmed: %s %s v%d synced %s ago", org, status, version, ago)
	}

	// A recently confirmed company is not asked again.
	verification.set("SUSPENDED", 4)
	if _, err := service.ReconcileVerifications(ctx, 100); err != nil {
		t.Fatal(err)
	}
	if org, _, version, _ := state(); org != "ACTIVE" || version != 3 {
		t.Fatalf("fresh projection refreshed again: %s v%d", org, version)
	}

	// Once due, a changed decision (a suspension whose event was lost) is applied.
	if _, err := h.pool.Exec(ctx, `UPDATE fleet_partner_organization_verification_requests SET synced_at = now() - interval '20 minutes' WHERE id=$1`, submission); err != nil {
		t.Fatal(err)
	}
	if _, err := service.ReconcileVerifications(ctx, 100); err != nil {
		t.Fatal(err)
	}
	if org, _, version, _ := state(); org != "SUSPENDED" || version != 4 {
		t.Fatalf("changed decision not applied: %s v%d", org, version)
	}
}
