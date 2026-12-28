package availabilityrepositories

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/google/uuid"

	"cosmicforge/logistics/services/driver-service/taxi/internal/database"
	availabilitymodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/models"
	"cosmicforge/logistics/shared/go/fleetevents"
)

func TestPlatformAvailabilityStateMapping(t *testing.T) {
	cases := map[availabilitymodels.OperationalState]string{
		availabilitymodels.StateAvailable: "ONLINE", availabilitymodels.StateOnTrip: "ONLINE", availabilitymodels.StateOffered: "ONLINE",
		availabilitymodels.StateOffline: "OFFLINE", availabilitymodels.StatePaused: "UNAVAILABLE", availabilitymodels.StateComplianceHold: "UNAVAILABLE",
	}
	for in, want := range cases {
		if got := PlatformAvailabilityState(in); got != want {
			t.Errorf("%s -> %s want %s", in, got, want)
		}
	}
}

// TestX4TransitionsEmitPlatformEvents proves the taxi producer (Fleet gap
// 60-2): a driver linked to a Fleet organization records
// provider.availability.changed only when the normalized state changes (trip
// sub-states stay ONLINE), both with the repository's own transaction and
// inside a caller's transaction; an unlinked driver records nothing.
func TestX4TransitionsEmitPlatformEvents(t *testing.T) {
	db := testDB(t)
	ctx := context.Background()
	_, file, _, _ := runtime.Caller(0)
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", "..", ".."))
	previous, _ := os.Getwd()
	if err := os.Chdir(root); err != nil {
		t.Fatal(err)
	}
	err := database.ApplyMigrations(ctx, db)
	_ = os.Chdir(previous)
	if err != nil {
		t.Fatalf("apply migrations: %v", err)
	}
	producer, err := fleetevents.NewPlatformOutbox("driver-taxi-service", "taxi_fleet_platform_outbox", "taxi_fleet_platform_event_versions")
	if err != nil {
		t.Fatal(err)
	}
	linked, unlinked := uuid.NewString(), uuid.NewString()
	org := "org_x4t_" + uuid.NewString()[:8]
	for _, id := range []string{linked, unlinked} {
		if _, err := db.Exec(ctx, `INSERT INTO taxi_providers (id, phone) VALUES ($1, $2)`, id, "+234"+uuid.NewString()[:10]); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := db.Exec(ctx, `INSERT INTO taxi_organization_provider_links(organization_id,provider_id,membership_id,state,idempotency_key,request_fingerprint)
		VALUES($1,$2,$3,'ACTIVE',$4,'fp')`, org, linked, "opm_"+uuid.NewString(), "idem-"+uuid.NewString()); err != nil {
		t.Fatal(err)
	}
	repo := NewPostgresOperationalStateRepository(db).WithPlatformEvents(producer)
	for _, id := range []string{linked, unlinked} {
		version := int64(0)
		for i, to := range []availabilitymodels.OperationalState{
			availabilitymodels.StateAvailable, availabilitymodels.StateOffered, availabilitymodels.StateOnTrip,
			availabilitymodels.StateAvailable, availabilitymodels.StateSafetyHold, availabilitymodels.StateOffline,
		} {
			var s availabilitymodels.State
			if i == 2 {
				// Inside a caller's transaction, as the booking lifecycle does.
				tx, err := db.Begin(ctx)
				if err != nil {
					t.Fatal(err)
				}
				if s, err = repo.Transition(ctx, tx, id, to, "test", nil, version); err != nil {
					t.Fatal(err)
				}
				if err := tx.Commit(ctx); err != nil {
					t.Fatal(err)
				}
			} else if s, err = repo.Transition(ctx, nil, id, to, "test", nil, version); err != nil {
				t.Fatal(err)
			}
			version = s.Version
		}
	}
	read := func(subject string) []string {
		t.Helper()
		rows, err := db.Query(ctx, `SELECT payload FROM taxi_fleet_platform_outbox WHERE aggregate_id=$1 ORDER BY (payload->'aggregate'->>'version')::int`, subject)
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
			if env.OrganizationID != org || env.Producer != "driver-taxi-service" {
				t.Fatalf("envelope = %+v", env)
			}
			out = append(out, data.AvailabilityState)
		}
		return out
	}
	got := read(linked)
	want := []string{"ONLINE", "UNAVAILABLE", "OFFLINE"}
	if len(got) != len(want) || got[0] != want[0] || got[1] != want[1] || got[2] != want[2] {
		t.Fatalf("linked states = %v want %v", got, want)
	}
	if n := len(read(unlinked)); n != 0 {
		t.Fatalf("unlinked driver emitted %d events", n)
	}
}
