package assetcapability

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/fleetevents"
)

// TestX4DecisionsRecordFleetPlatformEvents proves this service's producer
// (Fleet gap 60-2): provider standing changes, provider expiry, document
// decisions and document expiry are recorded as provider.verification.changed
// / vehicle.verification.changed in the deciding transaction, naming the
// owning provider service and no organization (Fleet resolves it), and a
// refused stale report records nothing.
func TestX4DecisionsRecordFleetPlatformEvents(t *testing.T) {
	h := newHarness(t)
	ctx := context.Background()
	producer, err := fleetevents.NewPlatformOutbox(ServiceName, "verification_fleet_platform_outbox", "verification_fleet_platform_event_versions")
	if err != nil {
		t.Fatal(err)
	}
	repo := NewRepository(h.pool).WithPlatformEvents(producer)
	past := time.Now().Add(-time.Hour)
	if _, err := repo.UpsertProviderVerification(ctx, ProviderVerification{Authority: AuthorityHauling, ProviderID: "prv-x4", Status: "VERIFIED", SourceVersion: 1, ExpiresAt: &past}); err != nil {
		t.Fatal(err)
	}
	if _, err := repo.UpsertProviderVerification(ctx, ProviderVerification{Authority: AuthorityHauling, ProviderID: "prv-x4", Status: "SUSPENDED", SourceVersion: 1}); err != ErrVersion {
		t.Fatalf("stale report err = %v", err)
	}
	if n, err := repo.ExpireProviderVerifications(ctx, time.Now(), 10); err != nil || n != 1 {
		t.Fatalf("expire providers n=%d err=%v", n, err)
	}
	var docID string
	if err := h.pool.QueryRow(ctx, `INSERT INTO vehicle_documents(authority,provider_id,asset_id,document_type,media_asset_id,status,expires_at,idempotency_key,request_fingerprint)
		VALUES('HAULING','prv-x4','trk-x4','INSURANCE','media-1','PENDING',now() - interval '1 minute','idem-x4','fp') RETURNING id::text`).Scan(&docID); err != nil {
		t.Fatal(err)
	}
	if _, err := repo.SetDocumentStatus(ctx, docID, 1, DocumentStatus("VALID"), ""); err != nil {
		t.Fatal(err)
	}
	if n, err := repo.ExpireDocuments(ctx, time.Now(), 10); err != nil || n != 1 {
		t.Fatalf("expire documents n=%d err=%v", n, err)
	}

	rows, err := h.pool.Query(ctx, `SELECT event_type, payload FROM verification_fleet_platform_outbox ORDER BY created_at, (payload->'aggregate'->>'version')::int`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var got []string
	for rows.Next() {
		var eventType string
		var body []byte
		if err := rows.Scan(&eventType, &body); err != nil {
			t.Fatal(err)
		}
		var env fleetevents.Envelope
		var data fleetevents.PlatformEventData
		_ = json.Unmarshal(body, &env)
		_ = json.Unmarshal(env.Data, &data)
		if env.OrganizationID != "" || data.OwnerService != "driver-hauling-service" || env.Producer != ServiceName {
			t.Fatalf("envelope = %+v data %+v", env, data)
		}
		got = append(got, eventType+":"+data.SubjectReference+":"+data.VerificationState)
	}
	want := []string{
		"provider.verification.changed:prv-x4:VERIFIED",
		"provider.verification.changed:prv-x4:EXPIRED",
		"vehicle.verification.changed:trk-x4:VERIFIED",
		"vehicle.verification.changed:trk-x4:EXPIRED",
	}
	if len(got) != len(want) {
		t.Fatalf("events = %v want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("events = %v want %v", got, want)
		}
	}
}
