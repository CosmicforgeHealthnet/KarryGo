package integration_test

import (
	"context"
	"errors"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	orgmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/models"
	orgrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/repositories"
	orgusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// forceOrganizationStatus places a test organization in a state directly.
// Test setup only: production code moves status through the state machine.
func forceOrganizationStatus(t *testing.T, pool *pgxpool.Pool, organizationID, status string) {
	t.Helper()
	if _, err := pool.Exec(context.Background(), `UPDATE fleet_partner_organizations SET status=$2 WHERE id=$1`, organizationID, status); err != nil {
		t.Fatalf("force organization status: %v", err)
	}
}

func section58OrgService(pool *pgxpool.Pool) *orgusecases.Service {
	return orgusecases.NewService(orgusecases.Options{
		Pool:          pool,
		Organizations: orgrepos.NewOrganizationRepository(pool),
		Onboarding:    orgrepos.NewOnboardingRepository(pool),
		Branches:      orgrepos.NewBranchRepository(pool),
		Settings:      orgrepos.NewSettingsRepository(pool),
		Events:        events.NewDomainPublisher(events.NewOutboxRepository(pool)),
	})
}

// TestSection58_OrganizationRepositoryRefusesIllegalTransition proves the
// repository itself enforces the 58.1 matrix, so no caller can skip it.
func TestSection58_OrganizationRepositoryRefusesIllegalTransition(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "S58 Illegal Co", "RC-S58-ILLEGAL")
	forceOrganizationStatus(t, pool, org.ID, orgmodels.OrganizationStatusActive)
	repo := orgrepos.NewOrganizationRepository(pool)
	err := repo.UpdateStatus(ctx, pool, org.ID, org.Version, orgmodels.StatusChange{
		PreviousStatus: orgmodels.OrganizationStatusActive, NewStatus: orgmodels.OrganizationStatusClosed,
		ActorType: "SYSTEM", ActorID: "test",
	})
	var invalid orgmodels.ErrInvalidTransition
	if err == nil || !errors.As(err, &invalid) {
		t.Fatalf("ACTIVE -> CLOSED must be refused, got %v", err)
	}
	// A stale previous status is refused even with the right version.
	if err := repo.UpdateStatus(ctx, pool, org.ID, org.Version, orgmodels.StatusChange{
		PreviousStatus: orgmodels.OrganizationStatusSuspended, NewStatus: orgmodels.OrganizationStatusActive,
		ActorType: "SYSTEM", ActorID: "test",
	}); err == nil {
		t.Fatal("transition from a status the row does not hold must be refused")
	}
	// Legal moves work and append history: ACTIVE -> RESTRICTED -> ACTIVE.
	svc := section58OrgService(pool)
	actor := tenant.Context{OrganizationID: org.ID, ActorType: tenant.ActorTypeSystem, ActorID: "test"}
	for _, target := range []string{orgmodels.OrganizationStatusRestricted, orgmodels.OrganizationStatusSuspended, orgmodels.OrganizationStatusActive} {
		if err := svc.Transition(ctx, orgusecases.TransitionInput{Tenant: actor, OrganizationID: org.ID, TargetStatus: target, ReasonCode: "test"}); err != nil {
			t.Fatalf("transition to %s: %v", target, err)
		}
	}
	history, err := repo.StatusHistory(ctx, org.ID)
	if err != nil || len(history) != 3 || history[0].NewStatus != orgmodels.OrganizationStatusActive {
		t.Fatalf("history = %+v, %v", history, err)
	}
	var events int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type LIKE 'organization.restricted%'`, org.ID).Scan(&events); err != nil || events != 1 {
		t.Fatalf("organization.restricted.v1 events = %d, %v", events, err)
	}
}

// TestSection58_ClosureRefusedOutsideOperatingStates proves a company that
// never became active cannot enter closure.
func TestSection58_ClosureRefusedOutsideOperatingStates(t *testing.T) {
	pool := testPool(t)
	org := createOrganization(t, pool, "S58 Draft Co", "RC-S58-DRAFT")
	svc := section58OrgService(pool)
	actor := tenant.Context{OrganizationID: org.ID, ActorType: tenant.ActorTypeOrganizationUser, ActorID: "owner"}
	if _, err := svc.RequestClosure(context.Background(), orgusecases.RequestClosureInput{Tenant: actor, ReasonCode: "x"}); err == nil {
		t.Fatal("closure of a PENDING_REVIEW organization must be refused")
	}
}

// TestSection58_ClosureCheckersReadFleetData proves each Fleet-owned
// obligation blocks closure while live and clears when resolved.
func TestSection58_ClosureCheckersReadFleetData(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "S58 Checker Co", "RC-S58-CHECK")
	svc := section58OrgService(pool)
	counter := orgrepos.NewClosureObligationRepository(pool)

	for _, code := range orgrepos.ClosureObligationCodes() {
		n, err := counter.CountObligation(ctx, code, org.ID)
		if err != nil || n != 0 {
			t.Fatalf("%s on an empty organization = %d, %v", code, n, err)
		}
	}
	// An open export and an active legal hold each block.
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_export_jobs(id,organization_id,export_type,status) VALUES($1,$2,'ORDERS','PENDING')`, ids.New("exp"), org.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_legal_holds(id,organization_id,scope_type,scope_reference,reason,created_by_actor_type,created_by_actor_id)VALUES($1,$2,'ORGANIZATION',$2,'x','ORGANIZATION_USER','legal')`, ids.New("lgh"), org.ID); err != nil {
		t.Fatal(err)
	}
	blocking := map[string]bool{}
	for _, checker := range svc.ClosureCheckers() {
		blocker := checker.Check(ctx, org.ID)
		if blocker.State == orgmodels.BlockerStateBlocking {
			blocking[blocker.BlockerCode] = true
		} else if blocker.State != orgmodels.BlockerStateCleared {
			t.Fatalf("%s = %s", blocker.BlockerCode, blocker.State)
		}
	}
	if !blocking[orgusecases.BlockerPendingExports] || !blocking[orgusecases.BlockerLegalHold] || len(blocking) != 2 {
		t.Fatalf("blocking = %v, want exactly pending_exports and legal_hold", blocking)
	}
	// A checker whose counter fails reports UNKNOWN, never CLEARED.
	if got := (orgusecases.ObligationChecker{Code: "legal_hold"}).Check(ctx, org.ID); got.State != orgmodels.BlockerStateUnknown {
		t.Fatalf("unconfigured checker = %s, want UNKNOWN", got.State)
	}
}
