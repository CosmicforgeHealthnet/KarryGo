package integration_test

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	providermodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	providerusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/synchronization"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

func x4PlatformEvent(t *testing.T, eventType, producer, org, subject string, version int64, data map[string]any) []byte {
	t.Helper()
	data["subjectReference"] = subject
	data["sourceVersion"] = version
	aggregate := "provider"
	if eventType == "vehicle.verification.changed" {
		aggregate = "vehicle"
	}
	body, err := json.Marshal(events.WireEnvelope{EventID: ids.New("evt"), EventType: eventType, SchemaVersion: 1,
		OccurredAt: time.Now().UTC(), Producer: producer,
		Aggregate:      events.WireAggregate{Type: aggregate, ID: subject, Version: version},
		OrganizationID: org, CorrelationID: "cor-x4", Data: mustJSON(t, data)})
	if err != nil {
		t.Fatal(err)
	}
	return body
}

// TestX4PlatformAvailabilityProjectionAndUnknownSubjects covers the 57.2
// projection the platform-events ingest now writes (forward-only by source
// version), the availability derivation reading it, unknown subjects being
// accepted and ignored instead of rejected, and a verification decision
// without an organization being resolved from Fleet's own membership.
func TestX4PlatformAvailabilityProjectionAndUnknownSubjects(t *testing.T) {
	f := newWS5Fixture(t, "X4 Availability Co")
	ctx := context.Background()
	sync := synchronization.New(f.pool, synchronization.Flags{Enabled: true})
	m := f.membership(t, providermodels.StatusActive)
	provider := *m.ProviderID
	dispatch := "driver-dispatch-delivery-service"

	ingest := func(caller string, body []byte, want string) {
		t.Helper()
		outcome, err := sync.IngestPlatformEvent(ctx, caller, body)
		if err != nil || outcome != want {
			t.Fatalf("ingest outcome=%q err=%v want %s", outcome, err, want)
		}
	}
	state := func() (string, int64) {
		t.Helper()
		var s string
		var v int64
		if err := f.pool.QueryRow(ctx, `SELECT availability_state, source_version FROM fleet_partner_provider_availability_projections
			WHERE membership_id=$1`, m.ID).Scan(&s, &v); err != nil {
			t.Fatalf("projection: %v", err)
		}
		return s, v
	}

	// Without a report the derivation is unchanged.
	a, err := f.service.Availability(ctx, f.scope, m.ID)
	if err != nil || a.Status != providerusecases.AvailabilityAvailable || a.Inputs.ProviderState != nil {
		t.Fatalf("baseline = %+v err=%v", a, err)
	}

	ingest(dispatch, x4PlatformEvent(t, "provider.availability.changed", dispatch, f.org, provider, 1, map[string]any{"availabilityState": "ONLINE"}), "PROCESSED")
	if s, v := state(); s != "ONLINE" || v != 1 {
		t.Fatalf("after v1 = %s/%d", s, v)
	}
	offline := x4PlatformEvent(t, "provider.availability.changed", dispatch, f.org, provider, 2, map[string]any{"availabilityState": "OFFLINE"})
	ingest(dispatch, offline, "PROCESSED")
	ingest(dispatch, offline, "DUPLICATE")
	// A late version-1 event (new id) never moves the projection back.
	ingest(dispatch, x4PlatformEvent(t, "provider.availability.changed", dispatch, f.org, provider, 1, map[string]any{"availabilityState": "ONLINE"}), "PROCESSED")
	if s, v := state(); s != "OFFLINE" || v != 2 {
		t.Fatalf("after stale = %s/%d", s, v)
	}
	a, err = f.service.Availability(ctx, f.scope, m.ID)
	if err != nil || a.Status != providerusecases.AvailabilityUnavailable || !ws5HasReason(a, "PROVIDER_OFFLINE") ||
		a.Inputs.ProviderState == nil || a.Inputs.ProviderState.SourceService != dispatch {
		t.Fatalf("offline availability = %+v err=%v", a, err)
	}
	ingest(dispatch, x4PlatformEvent(t, "provider.availability.changed", dispatch, f.org, provider, 3, map[string]any{"availabilityState": "UNAVAILABLE", "reasonCode": "SUSPENDED"}), "PROCESSED")
	if a, _ = f.service.Availability(ctx, f.scope, m.ID); !ws5HasReason(a, "PROVIDER_UNAVAILABLE") {
		t.Fatalf("unavailable reasons = %v", ws5ReasonCodes(a))
	}
	ingest(dispatch, x4PlatformEvent(t, "provider.availability.changed", dispatch, f.org, provider, 4, map[string]any{"availabilityState": "ONLINE"}), "PROCESSED")
	if a, _ = f.service.Availability(ctx, f.scope, m.ID); a.Status != providerusecases.AvailabilityAvailable {
		t.Fatalf("online again = %s %v", a.Status, ws5ReasonCodes(a))
	}

	// Unknown provider, unknown organization, and a provider of another
	// service: accepted and ignored, nothing projected, redelivery is a duplicate.
	unknown := x4PlatformEvent(t, "provider.availability.changed", dispatch, f.org, "prv_not_a_member", 1, map[string]any{"availabilityState": "ONLINE"})
	ingest(dispatch, unknown, "IGNORED")
	ingest(dispatch, unknown, "DUPLICATE")
	ingest(dispatch, x4PlatformEvent(t, "provider.availability.changed", dispatch, "org_unknown_x4", provider, 1, map[string]any{"availabilityState": "ONLINE"}), "IGNORED")
	ingest("driver-taxi-service", x4PlatformEvent(t, "provider.availability.changed", "driver-taxi-service", f.org, provider, 1, map[string]any{"availabilityState": "ONLINE"}), "IGNORED")
	if n := f.count(t, `SELECT count(*) FROM fleet_partner_synchronization_projections WHERE subject_reference IN ('prv_not_a_member') OR organization_id='org_unknown_x4'`); n != 0 {
		t.Fatalf("ignored events projected: %d", n)
	}

	// verification-compliance-service cannot know the organization: Fleet
	// resolves it from the membership of the owning service.
	verification := "verification-compliance-service"
	ingest(verification, x4PlatformEvent(t, "provider.verification.changed", verification, "", provider, 1,
		map[string]any{"verificationState": "SUSPENDED", "ownerService": dispatch}), "PROCESSED")
	if n := f.count(t, `SELECT count(*) FROM fleet_partner_synchronization_projections WHERE organization_id=$1
		AND projection_type='provider.verification.changed.v1' AND source_service=$2 AND subject_reference=$3`, f.org, verification, provider); n != 1 {
		t.Fatalf("verification projection rows = %d", n)
	}
	ingest(verification, x4PlatformEvent(t, "provider.verification.changed", verification, "", provider, 1,
		map[string]any{"verificationState": "SUSPENDED"}), "IGNORED")

	// Vehicle verification resolves by the asset's platform vehicle id.
	if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_assets(id,organization_id,branch_id,asset_code,asset_type,ownership_type,platform_vehicle_id)
		VALUES($1,$2,$3,'X4-VEH','TRUCK','COMPANY_OWNED','veh_x4_1')`, ids.New("ast"), f.org, f.branch); err != nil {
		t.Fatal(err)
	}
	ingest(dispatch, x4PlatformEvent(t, "vehicle.verification.changed", dispatch, f.org, "veh_x4_1", 1, map[string]any{"verificationState": "VERIFIED"}), "PROCESSED")
	ingest(dispatch, x4PlatformEvent(t, "vehicle.verification.changed", dispatch, f.org, "veh_unknown", 1, map[string]any{"verificationState": "VERIFIED"}), "IGNORED")
}
