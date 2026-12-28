package bookingrepositories

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/google/uuid"

	"cosmicforge/logistics/services/driver-service/taxi/internal/database"
	bookingmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/models"
	availabilityrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/repositories"
	"cosmicforge/logistics/shared/go/fleetevents"
)

// TestX6ReopenForRecoveryEmitsAvailability proves scheduled-risk recovery
// takes the provider OFFLINE through the operational-state transition: the
// history row and provider.availability.changed (OFFLINE) for the driver's
// Fleet organization commit with the reopen.
func TestX6ReopenForRecoveryEmitsAvailability(t *testing.T) {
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
	marketID, zoneID, providerID := seedFixture(t, db)
	org := "org_x6t_" + uuid.NewString()[:8]
	if _, err := db.Exec(ctx, `INSERT INTO taxi_organization_provider_links(organization_id,provider_id,membership_id,state,idempotency_key,request_fingerprint)
		VALUES($1,$2,$3,'ACTIVE',$4,'fp')`, org, providerID, "opm_"+uuid.NewString(), "idem-"+uuid.NewString()); err != nil {
		t.Fatal(err)
	}
	bookingID := uuid.NewString()
	if _, err := db.Exec(ctx, `INSERT INTO taxi_bookings (id, customer_id, provider_id, market_id, operating_zone_id, vehicle_class, status)
		VALUES ($1, $2, $3, $4, $5, 'economy', 'accepted')`, bookingID, uuid.NewString(), providerID, marketID, zoneID); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		c := context.Background()
		_, _ = db.Exec(c, `DELETE FROM taxi_recovery_cases WHERE booking_id=$1`, bookingID)
		_, _ = db.Exec(c, `DELETE FROM provider_operational_state_history WHERE provider_id=$1`, providerID)
		_, _ = db.Exec(c, `DELETE FROM provider_operational_state WHERE provider_id=$1`, providerID)
		_, _ = db.Exec(c, `DELETE FROM taxi_organization_provider_links WHERE provider_id=$1`, providerID)
	})
	producer, err := fleetevents.NewPlatformOutbox("driver-taxi-service", "taxi_fleet_platform_outbox", "taxi_fleet_platform_event_versions")
	if err != nil {
		t.Fatal(err)
	}
	states := availabilityrepositories.NewPostgresOperationalStateRepository(db).WithPlatformEvents(producer)
	s, err := states.Transition(ctx, nil, providerID, "AVAILABLE", "test", nil, 0)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = states.Transition(ctx, nil, providerID, "ON_TRIP", "test", &bookingID, s.Version); err != nil {
		t.Fatal(err)
	}

	repo := NewPostgresBookingRepository(db).WithOperationalStates(states)
	reopened, err := repo.ReopenForRecovery(ctx, bookingmodels.Booking{ID: bookingID, Status: bookingmodels.StatusAccepted}, providerID, "provider_offline")
	if err != nil || !reopened {
		t.Fatalf("reopen = %v, %v", reopened, err)
	}
	var state, reason string
	var bound *string
	if err := db.QueryRow(ctx, `SELECT state, reason, booking_id::text FROM provider_operational_state WHERE provider_id=$1`, providerID).Scan(&state, &reason, &bound); err != nil {
		t.Fatal(err)
	}
	if state != "OFFLINE" || reason != "scheduled_risk_recovery" || bound != nil {
		t.Fatalf("state=%s reason=%s booking=%v", state, reason, bound)
	}
	var history int
	_ = db.QueryRow(ctx, `SELECT count(*) FROM provider_operational_state_history WHERE provider_id=$1 AND to_state='OFFLINE' AND reason='scheduled_risk_recovery'`, providerID).Scan(&history)
	if history != 1 {
		t.Fatalf("history rows = %d", history)
	}
	rows, err := db.Query(ctx, `SELECT payload FROM taxi_fleet_platform_outbox WHERE aggregate_id=$1 ORDER BY (payload->'aggregate'->>'version')::int`, providerID)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got []string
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
		got = append(got, data.AvailabilityState+":"+data.ReasonCode)
	}
	if len(got) != 2 || got[0] != "ONLINE:test" || got[1] != "OFFLINE:scheduled_risk_recovery" {
		t.Fatalf("events = %v", got)
	}

	// A second monitor losing the race changes nothing and emits nothing.
	again, err := repo.ReopenForRecovery(ctx, bookingmodels.Booking{ID: bookingID}, providerID, "provider_offline")
	if err != nil || again {
		t.Fatalf("second reopen = %v, %v", again, err)
	}
}
