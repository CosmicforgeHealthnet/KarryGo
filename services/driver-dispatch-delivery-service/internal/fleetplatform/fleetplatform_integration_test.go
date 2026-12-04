package fleetplatform_test

import (
	"context"
	"encoding/json"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/availability"
	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/vehicle"
	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/verification"
	"cosmicforge/logistics/services/dispatch-delivery-service/internal/fleetplatform"
	"cosmicforge/logistics/shared/go/fleetevents"
)

func TestAvailabilityStateMapping(t *testing.T) {
	cases := []struct {
		status   string
		verified bool
		want     string
	}{{"online", true, "ONLINE"}, {"busy", true, "ONLINE"}, {"offline", true, "OFFLINE"}, {"online", false, "UNAVAILABLE"}}
	for _, c := range cases {
		if got := fleetplatform.AvailabilityState(c.status, c.verified); got != c.want {
			t.Errorf("%s/%v = %s want %s", c.status, c.verified, got, c.want)
		}
	}
}

// TestX4DispatchEmitsPlatformEvents runs the real repositories against a
// migrated dispatch database (cmd/test-migrate): availability transitions,
// verification decisions and bike decisions of a rider linked to a Fleet
// organization are recorded once per real change; an unlinked rider records
// nothing.
func TestX4DispatchEmitsPlatformEvents(t *testing.T) {
	dsn := os.Getenv("DISPATCH_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("DISPATCH_TEST_DATABASE_URL is not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	producer, err := fleetplatform.Producer("driver-dispatch-delivery-service")
	if err != nil {
		t.Fatal(err)
	}
	linked, unlinked := uuid.NewString(), uuid.NewString()
	org := "org_x4d_" + uuid.NewString()[:8]
	for i, id := range []string{linked, unlinked} {
		phone := "+234809" + uuid.NewString()[:7]
		if _, err := pool.Exec(ctx, `INSERT INTO providers(id,phone,full_name) VALUES($1,$2,'Rider')`, id, phone); err != nil {
			t.Fatalf("provider %d: %v", i, err)
		}
	}
	if _, err := pool.Exec(ctx, `INSERT INTO dispatch_organization_provider_links(organization_id,provider_id,membership_id,state,idempotency_key,request_fingerprint)
		VALUES($1,$2,$3,'ACTIVE',$4,'fp')`, org, linked, "opm_"+uuid.NewString(), "idem-"+uuid.NewString()); err != nil {
		t.Fatal(err)
	}

	repo := availability.NewPostgresRepository(pool).WithPlatformEvents(producer)
	now := time.Now().UTC()
	for _, id := range []string{linked, unlinked} {
		if _, err := repo.EnsureAvailability(ctx, id); err != nil {
			t.Fatal(err)
		}
		steps := []func() error{
			func() error { _, err := repo.SetVerifiedToGoOnline(ctx, id, true); return err },
			func() error { _, err := repo.SetOnline(ctx, id, now); return err },
			func() error { _, err := repo.SetBusy(ctx, id, now); return err }, // still ONLINE
			func() error { _, err := repo.SetOnline(ctx, id, now); return err },
			func() error { _, err := repo.SetOffline(ctx, id, now); return err },
			func() error { _, err := repo.SetVerifiedToGoOnline(ctx, id, false); return err },
		}
		for _, step := range steps {
			if err := step(); err != nil {
				t.Fatal(err)
			}
		}
	}
	states := func(subject, eventType string) []string {
		t.Helper()
		rows, err := pool.Query(ctx, `SELECT payload FROM dispatch_fleet_platform_outbox WHERE aggregate_id=$1 AND event_type=$2
			ORDER BY (payload->'aggregate'->>'version')::int`, subject, eventType)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		var out []string
		for rows.Next() {
			var body []byte
			if err := rows.Scan(&body); err != nil {
				t.Fatal(err)
			}
			var env fleetevents.Envelope
			var data fleetevents.PlatformEventData
			_ = json.Unmarshal(body, &env)
			_ = json.Unmarshal(env.Data, &data)
			if env.OrganizationID != org {
				t.Fatalf("organization = %s", env.OrganizationID)
			}
			out = append(out, data.Status)
		}
		return out
	}
	got := states(linked, fleetevents.EventProviderAvailabilityChanged)
	want := []string{"OFFLINE", "ONLINE", "OFFLINE", "UNAVAILABLE"}
	if len(got) != len(want) {
		t.Fatalf("availability states = %v want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("availability states = %v want %v", got, want)
		}
	}
	if n := len(states(unlinked, fleetevents.EventProviderAvailabilityChanged)); n != 0 {
		t.Fatalf("unlinked rider emitted %d events", n)
	}

	verifications := verification.NewPostgresRepository(pool).WithPlatformEvents(producer)
	if err := verifications.UpdateProviderVerificationStatus(ctx, linked, "verified"); err != nil {
		t.Fatal(err)
	}
	if _, err := verifications.SuspendProvider(ctx, verification.SuspensionInput{ProviderID: linked, ReasonCode: "FRAUD_REVIEW", ExpectedVersion: 1, CorrelationID: "cor", ActorID: "admin"}); err != nil {
		t.Fatal(err)
	}
	if got := states(linked, fleetevents.EventProviderVerificationChanged); len(got) != 2 || got[0] != "VERIFIED" || got[1] != "SUSPENDED" {
		t.Fatalf("verification states = %v", got)
	}

	var bikeID string
	if err := pool.QueryRow(ctx, `INSERT INTO bikes (provider_id, bike_type, brand, model, year, color, plate_number, chassis_number, verification_status, is_active, is_primary)
		VALUES ($1::uuid, 'dispatch_bike', 'Honda', 'CG125', 2021, 'red', $2, $3, 'pending', true, true) RETURNING id::text`,
		linked, "X4-"+uuid.NewString()[:6], "CH-"+uuid.NewString()[:8]).Scan(&bikeID); err != nil {
		t.Fatal(err)
	}
	bikes := vehicle.NewPostgresRepository(pool).WithPlatformEvents(producer)
	if _, err := bikes.AdminUpdateBikeStatus(ctx, bikeID, vehicle.VehicleSuspended); err != nil {
		t.Fatal(err)
	}
	if got := states(bikeID, fleetevents.EventVehicleVerificationChanged); len(got) != 1 || got[0] != "SUSPENDED" {
		t.Fatalf("bike states = %v", got)
	}
}

// TestX6BulkBikeSuspensionEmitsPerBike proves the bulk suspension that
// follows a provider suspension records vehicle.verification.changed
// (SUSPENDED) once per bike it changed, in its own transaction; a bike that
// was already suspended, and a repeat of the call, record nothing.
func TestX6BulkBikeSuspensionEmitsPerBike(t *testing.T) {
	dsn := os.Getenv("DISPATCH_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("DISPATCH_TEST_DATABASE_URL is not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	producer, err := fleetplatform.Producer("driver-dispatch-delivery-service")
	if err != nil {
		t.Fatal(err)
	}
	rider := uuid.NewString()
	org := "org_x6d_" + uuid.NewString()[:8]
	if _, err := pool.Exec(ctx, `INSERT INTO providers(id,phone,full_name) VALUES($1,$2,'Rider')`, rider, "+234809"+uuid.NewString()[:7]); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO dispatch_organization_provider_links(organization_id,provider_id,membership_id,state,idempotency_key,request_fingerprint)
		VALUES($1,$2,$3,'ACTIVE',$4,'fp')`, org, rider, "opm_"+uuid.NewString(), "idem-"+uuid.NewString()); err != nil {
		t.Fatal(err)
	}
	insertBike := func(status string, primary bool) string {
		t.Helper()
		var id string
		if err := pool.QueryRow(ctx, `INSERT INTO bikes (provider_id, bike_type, brand, model, year, color, plate_number, chassis_number, verification_status, is_active, is_primary)
			VALUES ($1::uuid, 'dispatch_bike', 'Honda', 'CG125', 2021, 'red', $2, $3, $4, $4 <> 'suspended', $5) RETURNING id::text`,
			rider, "X6-"+uuid.NewString()[:6], "CH-"+uuid.NewString()[:8], status, primary).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	verified, pending, already := insertBike("verified", true), insertBike("pending", false), insertBike("suspended", false)

	bikes := vehicle.NewPostgresRepository(pool).WithPlatformEvents(producer)
	for i := 0; i < 2; i++ {
		if err := bikes.SuspendAllBikesForProvider(ctx, rider, "provider suspended"); err != nil {
			t.Fatal(err)
		}
	}
	count := func(bikeID string) (events, audits int) {
		t.Helper()
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM dispatch_fleet_platform_outbox WHERE aggregate_id=$1 AND event_type=$2
			AND payload->'data'->>'verificationState'='SUSPENDED' AND payload->>'organizationId'=$3`,
			bikeID, fleetevents.EventVehicleVerificationChanged, org).Scan(&events)
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM bike_audit WHERE bike_id=$1::uuid AND to_status='suspended'`, bikeID).Scan(&audits)
		return events, audits
	}
	for _, id := range []string{verified, pending} {
		if events, audits := count(id); events != 1 || audits != 1 {
			t.Fatalf("bike %s: events=%d audits=%d, want 1/1", id, events, audits)
		}
	}
	if events, audits := count(already); events != 0 || audits != 0 {
		t.Fatalf("already-suspended bike: events=%d audits=%d", events, audits)
	}
	var active int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM bikes WHERE provider_id=$1::uuid AND (is_active OR verification_status<>'suspended')`, rider).Scan(&active)
	if active != 0 {
		t.Fatalf("%d bikes still active", active)
	}
}
