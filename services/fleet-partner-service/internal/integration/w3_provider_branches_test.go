package integration_test

import (
	"context"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	orgmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/models"
	orgrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/repositories"
	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	providerrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/repositories"
	providerusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// TestW3ProviderBranchAssignments covers spec 57.2 provider_branch_assignments
// and POST /providers/{id}/branches: one active primary, secondary
// placements, home_branch_id kept in sync, idempotent repeats, history kept,
// provider_branch.changed announced, and tenant isolation.
func TestW3ProviderBranchAssignments(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	repo := providerrepos.NewRepository(pool)
	service := providerusecases.NewService(providerusecases.Options{Pool: pool, Providers: repo,
		Organizations: activeOrgReader{}, Events: events.NewDomainPublisher(events.NewOutboxRepository(pool))})
	org := createOrganization(t, pool, "Branch Placement Co", "RC-W3-BR-1")
	other := createOrganization(t, pool, "Branch Placement Other", "RC-W3-BR-2")
	branches := orgrepos.NewBranchRepository(pool)
	mk := func(orgID, code string) string {
		b := &orgmodels.Branch{Code: code, Name: code, Type: "OFFICE", Timezone: "Africa/Lagos"}
		if err := branches.Create(ctx, pool, orgID, b); err != nil {
			t.Fatal(err)
		}
		return b.ID
	}
	hq, depot, yard, foreign := mk(org.ID, "HQ"), mk(org.ID, "DEPOT"), mk(org.ID, "YARD"), mk(other.ID, "HQ")
	providerID := "prv_w3_branch"
	membership := &providermodels.Membership{ProviderService: "driver-dispatch-delivery-service",
		ServiceCategory: providermodels.CategoryDispatch, OnboardingSource: providermodels.SourceSponsored,
		RelationshipType: providermodels.RelationshipEmployee, Status: providermodels.StatusActive,
		ProviderID: &providerID, HomeBranchID: &hq}
	if err := repo.CreateMembership(ctx, pool, org.ID, membership); err != nil {
		t.Fatal(err)
	}
	tc := tenant.Context{OrganizationID: org.ID, OrganizationUserID: "oru_w3", ActorType: tenant.ActorTypeOrganizationUser, ActorID: "oru_w3", CorrelationID: "corr-w3-branch"}

	// Creation opened the primary placement from the home branch.
	active, err := repo.ActiveBranchAssignments(ctx, nil, org.ID, membership.ID)
	if err != nil || len(active) != 1 || active[0].BranchID != hq || !active[0].IsPrimary {
		t.Fatalf("initial placements = %+v %v", active, err)
	}
	// Secondary placement.
	res, err := service.AssignBranch(ctx, providerusecases.AssignBranchInput{Tenant: tc, MembershipID: membership.ID, BranchID: depot})
	if err != nil || !res.Changed || len(res.Assignments) != 2 || *res.HomeBranchID != hq {
		t.Fatalf("secondary = %+v %v", res, err)
	}
	// Repeat is a no-op.
	if res, err = service.AssignBranch(ctx, providerusecases.AssignBranchInput{Tenant: tc, MembershipID: membership.ID, BranchID: depot}); err != nil || res.Changed {
		t.Fatalf("repeat = %+v %v", res, err)
	}
	// Promote the depot to primary: the old primary ends, home branch follows.
	if res, err = service.AssignBranch(ctx, providerusecases.AssignBranchInput{Tenant: tc, MembershipID: membership.ID, BranchID: depot, Primary: true}); err != nil || !res.Changed || *res.HomeBranchID != depot {
		t.Fatalf("promote = %+v %v", res, err)
	}
	loaded, _ := repo.GetMembership(ctx, org.ID, membership.ID)
	if loaded.HomeBranchID == nil || *loaded.HomeBranchID != depot {
		t.Fatalf("home branch = %v", loaded.HomeBranchID)
	}
	var primaries, total int
	_ = pool.QueryRow(ctx, `SELECT count(*) FILTER (WHERE is_primary AND ends_at IS NULL), count(*) FROM fleet_partner_provider_branch_assignments WHERE membership_id=$1`, membership.ID).Scan(&primaries, &total)
	if primaries != 1 || total != 3 {
		t.Fatalf("primaries=%d total=%d, want 1 active primary and 3 rows of history", primaries, total)
	}
	// PATCH home branch moves the primary placement as well.
	if _, err = service.UpdateMembership(ctx, providerusecases.UpdateMembershipInput{Tenant: tc, MembershipID: membership.ID, HomeBranchID: &yard}); err != nil {
		t.Fatal(err)
	}
	active, _ = repo.ActiveBranchAssignments(ctx, nil, org.ID, membership.ID)
	if len(active) != 1 || active[0].BranchID != yard || !active[0].IsPrimary {
		t.Fatalf("after PATCH placements = %+v", active)
	}
	// Another organization's branch is refused; another org cannot see the provider.
	if _, err = service.AssignBranch(ctx, providerusecases.AssignBranchInput{Tenant: tc, MembershipID: membership.ID, BranchID: foreign}); appStatus(err) != 422 {
		t.Fatalf("foreign branch = %v", err)
	}
	otc := tc
	otc.OrganizationID = other.ID
	if _, err = service.AssignBranch(ctx, providerusecases.AssignBranchInput{Tenant: otc, MembershipID: membership.ID, BranchID: foreign}); appStatus(err) != 404 {
		t.Fatalf("cross-tenant = %v", err)
	}
	var events int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND event_type='provider_branch.changed.v1' AND aggregate_id=$2`, org.ID, membership.ID).Scan(&events)
	if events != 3 {
		t.Fatalf("provider_branch.changed events = %d, want 3", events)
	}
	listed, err := service.ProviderBranches(ctx, tc, membership.ID)
	if err != nil || len(listed) != 1 || listed[0].BranchID != yard {
		t.Fatalf("branches read = %+v %v", listed, err)
	}
}
