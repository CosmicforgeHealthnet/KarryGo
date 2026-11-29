package integration_test

import (
	"context"
	"testing"

	eligibilitymodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/eligibility/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// While the platform does not run subscription billing there is no plan an
// organization could hold, so a missing subscription must not refuse work.
// Every other company and provider check still applies, and once billing is
// switched on the requirement is enforced again, never served from a decision
// taken while it was off.
func TestSubscriptionRequirementFollowsThePlatformBillingSwitch(t *testing.T) {
	ctx := context.Background()
	f := newEligibilityFixture(t, "Billing Switch Co", "RC-ELG-BILL")
	if _, err := f.pool.Exec(ctx, `DELETE FROM fleet_partner_finance_projections
		WHERE organization_id = $1 AND projection_type = 'SUBSCRIPTION'`, f.orgID); err != nil {
		t.Fatal(err)
	}

	// Billing on: no subscription refuses, as before.
	decision := f.evaluateProvider(t, eligibilitymodels.OperationAssignment)
	requireStatus(t, decision, eligibilitymodels.StatusIneligible)
	requireReason(t, decision, eligibilitymodels.ReasonCompanySubscriptionInactive)

	// Billing off: the same organization is eligible.
	off := newEligibilityServiceWithBilling(f.pool, f.authority, false)
	f.service = off
	decision = f.evaluateProvider(t, eligibilitymodels.OperationAssignment)
	requireStatus(t, decision, eligibilitymodels.StatusEligible)

	// Billing off does not relax anything else: an unverified provider and a
	// suspended company are still refused.
	f.authority.provider.VerificationState = platformclients.VehicleVerificationPending
	decision = f.evaluateProvider(t, eligibilitymodels.OperationAssignment)
	requireStatus(t, decision, eligibilitymodels.StatusIneligible)
	requireReason(t, decision, eligibilitymodels.ReasonProviderUnverified)
	f.authority.provider.VerificationState = platformclients.VehicleVerificationVerified

	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_organizations SET status = 'SUSPENDED' WHERE id = $1`, f.orgID); err != nil {
		t.Fatal(err)
	}
	decision = f.evaluateProvider(t, eligibilitymodels.OperationAssignment)
	if decision.Status == eligibilitymodels.StatusEligible {
		t.Fatal("a suspended company passed eligibility with billing off")
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_organizations SET status = 'ACTIVE' WHERE id = $1`, f.orgID); err != nil {
		t.Fatal(err)
	}

	// The eligible decision taken while billing was off is not reused once
	// billing is on: the requirement is evaluated afresh and refuses.
	decision = f.evaluateProvider(t, eligibilitymodels.OperationAssignment)
	requireStatus(t, decision, eligibilitymodels.StatusEligible)
	f.service = newEligibilityServiceWithBilling(f.pool, f.authority, true)
	decision = f.evaluateProvider(t, eligibilitymodels.OperationAssignment)
	requireStatus(t, decision, eligibilitymodels.StatusIneligible)
	requireReason(t, decision, eligibilitymodels.ReasonCompanySubscriptionInactive)
}
