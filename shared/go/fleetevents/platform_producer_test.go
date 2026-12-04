package fleetevents

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

func createPlatformTables(t *testing.T, q Querier) (string, string) {
	t.Helper()
	suffix := time.Now().UnixNano()
	outboxTable := fmt.Sprintf("fleet_platform_outbox_test_%d", suffix)
	versionTable := fmt.Sprintf("fleet_platform_versions_test_%d", suffix)
	ctx := context.Background()
	if _, err := q.Exec(ctx, fmt.Sprintf(`CREATE TABLE %s (
		id text PRIMARY KEY, event_type text NOT NULL, schema_version int NOT NULL CHECK (schema_version > 0),
		aggregate_type text NOT NULL, aggregate_id text NOT NULL, payload jsonb NOT NULL,
		status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING','PUBLISHED','DEAD_LETTERED')),
		available_at timestamptz NOT NULL DEFAULT now(), attempts int NOT NULL DEFAULT 0 CHECK (attempts >= 0),
		lease_owner text, lease_expires_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(),
		published_at timestamptz, last_error_redacted text NOT NULL DEFAULT '')`, outboxTable)); err != nil {
		t.Fatal(err)
	}
	if _, err := q.Exec(ctx, fmt.Sprintf(`CREATE TABLE %s (
		organization_id text NOT NULL, event_type text NOT NULL, subject_reference text NOT NULL,
		source_version bigint NOT NULL CHECK (source_version > 0), last_state text NOT NULL DEFAULT '',
		updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (organization_id, event_type, subject_reference))`, versionTable)); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_, _ = q.Exec(context.Background(), "DROP TABLE IF EXISTS "+outboxTable)
		_, _ = q.Exec(context.Background(), "DROP TABLE IF EXISTS "+versionTable)
	})
	return outboxTable, versionTable
}

func TestNormalizeVerificationState(t *testing.T) {
	cases := map[string]string{"verified": VerificationVerified, "complete": VerificationVerified, "pending_verification": VerificationPending,
		"rejected": VerificationRejected, "suspended": VerificationSuspended, "EXPIRED": VerificationExpired, "active": ""}
	for in, want := range cases {
		if got := NormalizeVerificationState(in); got != want {
			t.Errorf("%s -> %q, want %q", in, got, want)
		}
	}
	if _, err := NewPlatformOutbox("svc", "bad table", "ok_table"); err == nil {
		t.Fatal("invalid table name accepted")
	}
}

// TestPlatformOutboxContiguousVersionsDedupeAndRelay proves the producer
// contract: one envelope per real state change, contiguous source versions
// per (organization, type, subject), nothing for a repeated state, and the
// relay delivers the stored Section 61 envelope signed as the producer.
func TestPlatformOutboxContiguousVersionsDedupeAndRelay(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	outboxTable, versionTable := createPlatformTables(t, pool)
	p, err := NewPlatformOutbox("driver-hauling-service", outboxTable, versionTable)
	if err != nil {
		t.Fatal(err)
	}
	ev := PlatformEvent{EventType: EventProviderAvailabilityChanged, SubjectReference: "prv-1", ProviderID: "prv-1", State: AvailabilityOnline}
	if err := p.EmitForOrganizations(ctx, pool, []string{"org_a", "org_b", "org_a", ""}, ev); err != nil {
		t.Fatal(err)
	}
	// Same state again: nothing.
	if emitted, err := p.Emit(ctx, pool, PlatformEvent{EventType: EventProviderAvailabilityChanged, OrganizationID: "org_a", SubjectReference: "prv-1", State: AvailabilityOnline}); err != nil || emitted {
		t.Fatalf("repeat emitted=%v err=%v", emitted, err)
	}
	ev.State = AvailabilityOffline
	if err := p.EmitForOrganizations(ctx, pool, []string{"org_a"}, ev); err != nil {
		t.Fatal(err)
	}
	if _, err := p.Emit(ctx, pool, PlatformEvent{EventType: "trip.created"}); err == nil {
		t.Fatal("unsupported type accepted")
	}

	var count int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM "+outboxTable).Scan(&count); err != nil || count != 3 {
		t.Fatalf("outbox rows = %d err=%v", count, err)
	}
	var version int64
	if err := pool.QueryRow(ctx, "SELECT source_version FROM "+versionTable+" WHERE organization_id='org_a'").Scan(&version); err != nil || version != 2 {
		t.Fatalf("org_a version = %d err=%v", version, err)
	}

	var received atomic.Int32
	secret := []byte("platform-secret")
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{"driver-hauling-service": secret}, time.Minute)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != PlatformEventsPath {
			t.Errorf("path = %s", r.URL.Path)
		}
		body, caller, err := verifyForTest(verifier, r)
		if err != nil || caller != "driver-hauling-service" {
			t.Errorf("signature: caller=%q err=%v", caller, err)
		}
		var env Envelope
		if err := json.Unmarshal(body, &env); err != nil || env.Producer != "driver-hauling-service" || env.OrganizationID == "" || env.Aggregate.Version < 1 {
			t.Errorf("envelope = %+v err=%v", env, err)
		}
		var data PlatformEventData
		_ = json.Unmarshal(env.Data, &data)
		if data.SourceVersion != env.Aggregate.Version || data.SubjectReference != "prv-1" || data.AvailabilityState == "" {
			t.Errorf("data = %+v", data)
		}
		received.Add(1)
		w.WriteHeader(http.StatusAccepted)
	}))
	defer server.Close()
	relay, err := p.Relay(pool, server.URL, secret, time.Second, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := relay.RunPass(ctx); err != nil {
		t.Fatal(err)
	}
	if received.Load() != 3 {
		t.Fatalf("received %d", received.Load())
	}
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM "+outboxTable+" WHERE status='PUBLISHED'").Scan(&count); err != nil || count != 3 {
		t.Fatalf("published = %d err=%v", count, err)
	}
}

func verifyForTest(v *serviceauth.Verifier, r *http.Request) ([]byte, string, error) {
	caller, err := v.VerifyRequest(r)
	if err != nil {
		return nil, "", err
	}
	body, err := io.ReadAll(r.Body)
	return body, caller, err
}
