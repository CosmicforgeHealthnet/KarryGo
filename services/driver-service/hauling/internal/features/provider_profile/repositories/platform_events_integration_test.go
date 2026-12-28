package providerprofilerepositories

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/driver-service/hauling/internal/database"
	"cosmicforge/logistics/shared/go/fleetevents"
)

func migratedPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("HAULING_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("HAULING_TEST_DATABASE_URL is required")
	}
	pool, err := pgxpool.New(context.Background(), dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	_, file, _, _ := runtime.Caller(0)
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "..", ".."))
	previous, _ := os.Getwd()
	if err := os.Chdir(root); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = os.Chdir(previous) }()
	if err := database.ApplyMigrations(context.Background(), pool); err != nil {
		t.Fatalf("apply migrations: %v", err)
	}
	return pool
}

// TestX6ProfileSubmissionEmitsPendingVerification proves a profile submission
// that moves a Fleet-linked provider from profile_required to
// pending_verification records provider.verification.changed (PENDING) in the
// same transaction; a re-submission, a plain profile edit and an unlinked
// provider record nothing.
func TestX6ProfileSubmissionEmitsPendingVerification(t *testing.T) {
	pool := migratedPool(t)
	ctx := context.Background()
	producer, err := fleetevents.NewPlatformOutbox("driver-hauling-service", "hauling_fleet_platform_outbox", "hauling_fleet_platform_event_versions")
	if err != nil {
		t.Fatal(err)
	}
	linked, unlinked := uuid.NewString(), uuid.NewString()
	org := "org_x6_" + uuid.NewString()[:8]
	if _, err := pool.Exec(ctx, `INSERT INTO truck_providers(id,first_name,status,onboarding_status) VALUES($1,'TEST_ONLY','active','profile_required'),($2,'TEST_ONLY','active','profile_required')`, linked, unlinked); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO hauling_organization_provider_links(organization_id,provider_id,membership_id,state) VALUES($1,$2,$3,'ACTIVE')`, org, linked, "opm_"+uuid.NewString()); err != nil {
		t.Fatal(err)
	}
	repo := NewPostgresProfileRepository(pool).WithPlatformEvents(producer)
	for _, id := range []string{linked, unlinked} {
		// A plain edit first: no status change, nothing emitted.
		if _, err := repo.UpdateProfile(ctx, UpdateProfileParams{ProviderID: id, FirstName: "TEST_ONLY"}); err != nil {
			t.Fatal(err)
		}
		for i := 0; i < 2; i++ {
			p, err := repo.UpdateProfile(ctx, UpdateProfileParams{ProviderID: id, FirstName: "TEST_ONLY", SubmitForVerification: true})
			if err != nil {
				t.Fatal(err)
			}
			if p.OnboardingStatus != "pending_verification" {
				t.Fatalf("onboarding status = %s", p.OnboardingStatus)
			}
		}
	}
	read := func(subject string) []string {
		t.Helper()
		rows, err := pool.Query(ctx, `SELECT payload FROM hauling_fleet_platform_outbox WHERE aggregate_id=$1 AND event_type=$2`, subject, fleetevents.EventProviderVerificationChanged)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		var out []string
		for rows.Next() {
			var body []byte
			_ = rows.Scan(&body)
			var env fleetevents.Envelope
			var data fleetevents.PlatformEventData
			_ = json.Unmarshal(body, &env)
			_ = json.Unmarshal(env.Data, &data)
			if env.OrganizationID != org {
				t.Fatalf("organization = %s", env.OrganizationID)
			}
			out = append(out, data.VerificationState+":"+data.ReasonCode)
		}
		return out
	}
	if got := read(linked); len(got) != 1 || got[0] != "PENDING:PROFILE_SUBMITTED" {
		t.Fatalf("linked events = %v", got)
	}
	if got := read(unlinked); len(got) != 0 {
		t.Fatalf("unlinked events = %v", got)
	}
}
