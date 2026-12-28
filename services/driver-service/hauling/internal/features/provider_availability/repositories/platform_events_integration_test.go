package availabilityrepositories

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
	providerapprovalrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_approval/repositories"
	"cosmicforge/logistics/services/driver-service/hauling/internal/features/restrictions"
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

// TestX4AvailabilityAndApprovalEmitPlatformEvents proves the hauling
// producer (Fleet gap 60-2): a provider linked to a Fleet organization emits
// provider.availability.changed on real transitions only (heartbeats that
// re-mark AVAILABLE emit nothing), an unlinked provider emits nothing, and
// approval emits provider and truck verification in the approval transaction.
func TestX4AvailabilityAndApprovalEmitPlatformEvents(t *testing.T) {
	pool := migratedPool(t)
	ctx := context.Background()
	producer, err := fleetevents.NewPlatformOutbox("driver-hauling-service", "hauling_fleet_platform_outbox", "hauling_fleet_platform_event_versions")
	if err != nil {
		t.Fatal(err)
	}
	linked, unlinked, truck := uuid.NewString(), uuid.NewString(), uuid.NewString()
	org := "org_x4_" + uuid.NewString()[:8]
	for _, stmt := range []struct {
		sql  string
		args []any
	}{
		{`INSERT INTO truck_providers(id,first_name,status,onboarding_status) VALUES($1,'TEST_ONLY','active','pending_verification'),($2,'TEST_ONLY','active','pending_verification')`, []any{linked, unlinked}},
		{`INSERT INTO trucks(id,provider_id,truck_type,capacity_kg,plate_number,status) VALUES($1,$2,'flatbed',2000,$3,'inactive')`, []any{truck, linked, "X4-" + truck[:8]}},
		{`INSERT INTO hauling_organization_provider_links(organization_id,provider_id,membership_id,state) VALUES($1,$2,$3,'ACTIVE')`, []any{org, linked, "opm_" + uuid.NewString()}},
		{`INSERT INTO hauling_organization_truck_links(organization_id,truck_id,state) VALUES($1,$2,'ACTIVE')`, []any{org, truck}},
	} {
		if _, err := pool.Exec(ctx, stmt.sql, stmt.args...); err != nil {
			t.Fatal(err)
		}
	}
	store := NewPostgresAuthorityStore(pool).WithPlatformEvents(producer)
	for _, step := range []struct{ state, reason string }{
		{"AVAILABLE", "PROVIDER_ONLINE"}, {"AVAILABLE", "HEARTBEAT"}, {"AVAILABLE", "HEARTBEAT"}, {"UNAVAILABLE", "PROVIDER_OFFLINE"},
	} {
		for _, p := range []string{linked, unlinked} {
			if err := store.SetAuthorityState(ctx, p, step.state, step.state == "AVAILABLE", step.reason); err != nil {
				t.Fatal(err)
			}
		}
	}
	type row struct {
		eventType string
		body      []byte
	}
	read := func(subject string) []row {
		t.Helper()
		rows, err := pool.Query(ctx, `SELECT event_type, payload FROM hauling_fleet_platform_outbox WHERE aggregate_id=$1 ORDER BY created_at, (payload->'aggregate'->>'version')::int`, subject)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		var out []row
		for rows.Next() {
			var r row
			if err := rows.Scan(&r.eventType, &r.body); err != nil {
				t.Fatal(err)
			}
			out = append(out, r)
		}
		return out
	}
	events := read(linked)
	if len(events) != 2 {
		t.Fatalf("linked provider events = %d, want ONLINE then OFFLINE", len(events))
	}
	for i, want := range []string{"ONLINE", "OFFLINE"} {
		var env fleetevents.Envelope
		var data fleetevents.PlatformEventData
		_ = json.Unmarshal(events[i].body, &env)
		_ = json.Unmarshal(env.Data, &data)
		if env.OrganizationID != org || data.AvailabilityState != want || data.SourceVersion != int64(i+1) || env.Producer != "driver-hauling-service" {
			t.Fatalf("event %d = %+v data %+v", i, env, data)
		}
	}
	if n := len(read(unlinked)); n != 0 {
		t.Fatalf("unlinked provider emitted %d events", n)
	}

	approvals := providerapprovalrepositories.NewPostgresRepository(pool).WithPlatformEvents(producer)
	if _, err := approvals.Approve(ctx, linked, true); err != nil {
		t.Fatal(err)
	}
	verification := 0
	for _, r := range read(linked) {
		if r.eventType == fleetevents.EventProviderVerificationChanged {
			verification++
		}
	}
	truckEvents := read(truck)
	if verification != 1 || len(truckEvents) != 1 || truckEvents[0].eventType != fleetevents.EventVehicleVerificationChanged {
		t.Fatalf("approval events: provider=%d truck=%d", verification, len(truckEvents))
	}
}

// TestX4MembershipAndOrganizationRestrictionsReachTheMarketplace proves the
// open-marketplace gate sees Fleet restrictions keyed by organization or by
// membership id, which the matcher (keyed by provider id) previously missed.
func TestX4MembershipAndOrganizationRestrictionsReachTheMarketplace(t *testing.T) {
	pool := migratedPool(t)
	ctx := context.Background()
	service := restrictions.New(pool)
	provider, membership := uuid.NewString(), "opm_"+uuid.NewString()
	org := "org_x4r_" + uuid.NewString()[:8]
	if _, err := pool.Exec(ctx, `INSERT INTO truck_providers(id,first_name,status) VALUES($1,'TEST_ONLY','active')`, provider); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO hauling_organization_provider_links(organization_id,provider_id,membership_id,state) VALUES($1,$2,$3,'ACTIVE')`, org, provider, membership); err != nil {
		t.Fatal(err)
	}
	check := func(want bool) {
		t.Helper()
		got, err := service.ProviderOrganizationRestricted(ctx, provider)
		if err != nil || got != want {
			t.Fatalf("restricted = %v err=%v want %v", got, err, want)
		}
	}
	check(false)
	apply := func(subjectType, ref, op string) {
		t.Helper()
		if _, err := service.Apply(ctx, restrictions.Command{OperationReference: op, OrganizationID: org, SubjectType: subjectType,
			SubjectReference: ref, ReasonCode: "FLEET_TEST", SourceReference: op, SourceVersion: 1}); err != nil {
			t.Fatal(err)
		}
	}
	apply("PROVIDER", membership, "op-"+uuid.NewString())
	check(true)
	if _, err := service.Clear(ctx, restrictions.Command{OperationReference: "op-" + uuid.NewString(), OrganizationID: org, SubjectType: "PROVIDER",
		SubjectReference: membership, ReasonCode: "FLEET_TEST", SourceReference: "clear", SourceVersion: 2}); err != nil {
		t.Fatal(err)
	}
	check(false)
	apply("ORGANIZATION", org, "op-"+uuid.NewString())
	check(true)
	// A restriction of another organization does not leak.
	other := uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO truck_providers(id,first_name,status) VALUES($1,'TEST_ONLY','active')`, other); err != nil {
		t.Fatal(err)
	}
	if got, _ := service.ProviderOrganizationRestricted(ctx, other); got {
		t.Fatal("unlinked provider restricted")
	}
}
