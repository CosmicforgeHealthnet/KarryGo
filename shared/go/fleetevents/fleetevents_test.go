package fleetevents

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/serviceauth"
)

func envelopeJSON(t *testing.T, id, eventType string, version int64, data map[string]any) []byte {
	t.Helper()
	body, err := json.Marshal(map[string]any{
		"eventId": id, "eventType": eventType, "schemaVersion": 1,
		"occurredAt": "2026-12-03T10:15:30.123Z", "producer": Producer,
		"aggregate":      map[string]any{"type": "organization", "id": "org_1", "version": version},
		"organizationId": "org_1", "actor": map[string]any{"type": "staff", "id": "stf_1"},
		"correlationId": "corr-1", "data": data, "unknownTopLevel": true,
		"metadata": map[string]any{"classification": "internal", "retentionClass": "operational", "backfill": false},
	})
	if err != nil {
		t.Fatal(err)
	}
	return body
}

func TestDecodeValidatesTheContract(t *testing.T) {
	good := envelopeJSON(t, "evt_1", "organization.suspended", 3, map[string]any{})
	env, err := Decode(good)
	if err != nil {
		t.Fatalf("decode: %v", err)
	}
	if env.Aggregate.Version != 3 || env.Name() != "organization.suspended" || env.Metadata.RetentionClass != "operational" {
		t.Fatalf("unexpected envelope %+v", env)
	}
	for name, mutate := range map[string]func(map[string]any){
		"missing id":     func(m map[string]any) { delete(m, "eventId") },
		"wrong producer": func(m map[string]any) { m["producer"] = "someone-else" },
		"zero version": func(m map[string]any) {
			m["aggregate"] = map[string]any{"type": "organization", "id": "o", "version": 0}
		},
		"bad schema":       func(m map[string]any) { m["schemaVersion"] = 0 },
		"no occurredAt":    func(m map[string]any) { delete(m, "occurredAt") },
		"data not object":  func(m map[string]any) { m["data"] = []int{1} },
		"aggregate absent": func(m map[string]any) { delete(m, "aggregate") },
	} {
		var m map[string]any
		_ = json.Unmarshal(good, &m)
		mutate(m)
		raw, _ := json.Marshal(m)
		if _, err := Decode(raw); !errors.Is(err, ErrInvalidEnvelope) {
			t.Errorf("%s: want invalid envelope, got %v", name, err)
		}
	}
}

func TestNormalizeTypeStripsOnlyAVersionSuffix(t *testing.T) {
	cases := map[string]string{
		"organization.suspended.v1": "organization.suspended",
		"organization.suspended":    "organization.suspended",
		"a.v2":                      "a",
		"organization.vehicle":      "organization.vehicle",
		"x.vabc":                    "x.vabc",
	}
	for in, want := range cases {
		if got := NormalizeType(in); got != want {
			t.Errorf("NormalizeType(%q)=%q want %q", in, got, want)
		}
	}
}

func decision(t *testing.T, eventType string, aggregateType string, data map[string]any, category string) (RestrictionDecision, string, bool) {
	t.Helper()
	raw, _ := json.Marshal(data)
	env := Envelope{EventID: "evt_9", EventType: eventType, SchemaVersion: 1, OccurredAt: time.Now(), Producer: Producer,
		Aggregate: Aggregate{Type: aggregateType, ID: "agg_1", Version: 4}, OrganizationID: "org_1", Data: raw}
	return RestrictionFor(env, category)
}

func TestRestrictionForOrganizationLifecycle(t *testing.T) {
	d, _, ok := decision(t, "organization.suspended", "organization", nil, "DISPATCH")
	if !ok || d.State != StateApplied || d.SubjectType != SubjectOrganization || d.SubjectReference != "org_1" ||
		d.ReasonCode != "ORGANIZATION_SUSPENDED" || d.SourceVersion != 4 || d.OperationReference != "fleet-event:evt_9" {
		t.Fatalf("suspend: %+v ok=%v", d, ok)
	}
	d, _, ok = decision(t, "organization.status_changed", "organization", map[string]any{"status": "REINSTATED"}, "TAXI")
	if !ok || d.State != StateCleared {
		t.Fatalf("reinstate: %+v", d)
	}
	d, _, ok = decision(t, "organization.restricted.v1", "organization", map[string]any{"reasonCode": "COMPLIANCE_LAPSED"}, "")
	if !ok || d.State != StateApplied || d.ReasonCode != "COMPLIANCE_LAPSED" {
		t.Fatalf("restricted with reason: %+v", d)
	}
	if _, reason, ok := decision(t, "organization.created", "organization", nil, ""); ok || reason != SkipNoStateChange {
		t.Fatalf("created must change nothing, got %v %s", ok, reason)
	}
	if _, reason, ok := decision(t, "invoice.paid", "invoice", nil, ""); ok || reason != SkipNotEligibilityEvent {
		t.Fatalf("unrelated event, got %v %s", ok, reason)
	}
}

func TestRestrictionForMembershipUsesMembershipIDAndCategory(t *testing.T) {
	d, _, ok := decision(t, "provider_membership.suspended", "provider_membership", map[string]any{"membershipId": "mem_7", "serviceCategory": "DISPATCH"}, "DISPATCH")
	if !ok || d.SubjectType != SubjectProvider || d.SubjectReference != "mem_7" || d.State != StateApplied {
		t.Fatalf("membership suspend: %+v", d)
	}
	d, _, ok = decision(t, "organization.provider.membership_changed", "provider_membership", map[string]any{"status": "ACTIVE"}, "HAULING")
	if !ok || d.SubjectReference != "agg_1" || d.State != StateCleared {
		t.Fatalf("membership reactivated falls back to aggregate id: %+v", d)
	}
	if _, reason, ok := decision(t, "provider_membership.ended", "provider_membership", map[string]any{"serviceCategory": "TAXI"}, "DISPATCH"); ok || reason != SkipOtherCategory {
		t.Fatalf("other category must be skipped, got %v %s", ok, reason)
	}
	if _, _, ok := decision(t, "provider_membership.ended", "provider_membership", map[string]any{"serviceCategory": "HAULAGE"}, "HAULING"); !ok {
		t.Fatal("HAULAGE must be the same category as HAULING")
	}
}

func TestRestrictionForAssetNeedsAPlatformReference(t *testing.T) {
	if _, reason, ok := decision(t, "organization.asset.blocked", "asset", map[string]any{}, "HAULING"); ok || reason != SkipNoPlatformReference {
		t.Fatalf("asset without platform reference must be skipped, got %v %s", ok, reason)
	}
	d, _, ok := decision(t, "asset.restricted", "asset", map[string]any{"platformVehicleReference": "truck_3"}, "HAULING")
	if !ok || d.SubjectType != SubjectAsset || d.SubjectReference != "truck_3" || d.ReasonCode != "ASSET_RESTRICTED" {
		t.Fatalf("asset restricted: %+v", d)
	}
	d, _, ok = decision(t, "asset.returned_to_service", "asset", map[string]any{"vehicleId": "truck_3"}, "HAULING")
	if !ok || d.State != StateCleared {
		t.Fatalf("asset returned: %+v", d)
	}
}

// --- handler against real PostgreSQL ---------------------------------------

func testPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	url := os.Getenv("FLEETEVENTS_TEST_DATABASE_URL")
	if url == "" {
		t.Skip("FLEETEVENTS_TEST_DATABASE_URL is not set")
	}
	pool, err := pgxpool.New(context.Background(), url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

func createInboxTable(t *testing.T, pool *pgxpool.Pool) string {
	t.Helper()
	table := fmt.Sprintf("fleetevents_inbox_test_%d", time.Now().UnixNano())
	_, err := pool.Exec(context.Background(), fmt.Sprintf(`CREATE TABLE %s (
		event_id text PRIMARY KEY, event_type text NOT NULL, schema_version int NOT NULL CHECK (schema_version > 0),
		organization_id text NOT NULL DEFAULT '', aggregate_type text NOT NULL, aggregate_id text NOT NULL,
		aggregate_version bigint NOT NULL CHECK (aggregate_version > 0), data_hash text NOT NULL, outcome text NOT NULL,
		backfill boolean NOT NULL DEFAULT false, occurred_at timestamptz NOT NULL, received_at timestamptz NOT NULL DEFAULT now(),
		envelope jsonb NOT NULL)`, table))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = pool.Exec(context.Background(), "DROP TABLE IF EXISTS "+table) })
	return table
}

func signed(t *testing.T, caller string, secret []byte, body []byte) *http.Request {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, IngestPath, bytes.NewReader(body))
	if err := serviceauth.SignRequest(req, caller, secret, body, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	return req
}

func TestHandlerDedupesClassifiesAndRefusesOtherCallers(t *testing.T) {
	gin.SetMode(gin.TestMode)
	pool := testPool(t)
	inbox, err := NewInbox(pool, createInboxTable(t, pool))
	if err != nil {
		t.Fatal(err)
	}
	var calls atomic.Int32
	var failNext atomic.Value
	failNext.Store("")
	handler, _ := NewHandler("test", inbox, func(_ context.Context, env Envelope) (string, error) {
		calls.Add(1)
		switch failNext.Swap("") {
		case "permanent":
			return "", Permanent(errors.New("cannot apply"))
		case "transient":
			return "", errors.New("database down")
		}
		if env.Name() == "something.unknown" {
			return OutcomeIgnored, nil
		}
		return OutcomeApplied, nil
	})
	secret := []byte("fleet-secret")
	router := gin.New()
	Register(router, serviceauth.Secrets{Producer: secret, "other-service": []byte("other")}, handler)

	do := func(req *http.Request) (int, map[string]any) {
		w := httptest.NewRecorder()
		router.ServeHTTP(w, req)
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out
	}

	body := envelopeJSON(t, "evt_a", "organization.suspended", 1, map[string]any{})
	if code, out := do(signed(t, Producer, secret, body)); code != 200 || out["data"].(map[string]any)["duplicate"] != false {
		t.Fatalf("first delivery: %d %v", code, out)
	}
	if code, out := do(signed(t, Producer, secret, body)); code != 200 || out["data"].(map[string]any)["duplicate"] != true {
		t.Fatalf("redelivery must be a 200 duplicate: %d %v", code, out)
	}
	if calls.Load() != 1 {
		t.Fatalf("processor ran %d times, want 1", calls.Load())
	}
	var outcome, eventType string
	if err := pool.QueryRow(context.Background(), "SELECT outcome, event_type FROM "+inbox.Table()+" WHERE event_id='evt_a'").Scan(&outcome, &eventType); err != nil || outcome != OutcomeApplied || eventType != "organization.suspended" {
		t.Fatalf("inbox row: %s %s %v", outcome, eventType, err)
	}

	if code, out := do(signed(t, Producer, secret, envelopeJSON(t, "evt_u", "something.unknown", 1, nil))); code != 200 || out["data"].(map[string]any)["outcome"] != OutcomeIgnored {
		t.Fatalf("unknown type must be accepted and ignored: %d %v", code, out)
	}
	if code, _ := do(signed(t, "other-service", []byte("other"), body)); code != http.StatusForbidden {
		t.Fatalf("other caller: %d", code)
	}
	unsigned := httptest.NewRequest(http.MethodPost, IngestPath, bytes.NewReader(body))
	if code, _ := do(unsigned); code != http.StatusUnauthorized {
		t.Fatalf("unsigned: %d", code)
	}
	if code, _ := do(signed(t, Producer, secret, []byte(`{"eventId":"x"}`))); code != http.StatusBadRequest {
		t.Fatalf("malformed: %d", code)
	}

	failNext.Store("permanent")
	if code, _ := do(signed(t, Producer, secret, envelopeJSON(t, "evt_p", "organization.suspended", 2, nil))); code != http.StatusUnprocessableEntity {
		t.Fatalf("permanent: %d", code)
	}
	failNext.Store("transient")
	transientBody := envelopeJSON(t, "evt_t", "organization.suspended", 3, nil)
	if code, _ := do(signed(t, Producer, secret, transientBody)); code < 500 {
		t.Fatalf("transient must be retryable 5xx: %d", code)
	}
	// Neither a rejection nor a transient failure is recorded, so a retry or
	// an operator replay is processed for real.
	if code, out := do(signed(t, Producer, secret, transientBody)); code != 200 || out["data"].(map[string]any)["duplicate"] != false {
		t.Fatalf("retry after transient: %d %v", code, out)
	}
	if !strings.HasPrefix(inbox.Table(), "fleetevents_inbox_test_") {
		t.Fatal("unexpected table")
	}
}

func TestRestrictionProcessorAppliesOnlyEligibilityEvents(t *testing.T) {
	var got []RestrictionDecision
	process := RestrictionProcessor("TAXI", func(_ context.Context, d RestrictionDecision) error {
		got = append(got, d)
		return nil
	})
	env, err := Decode(envelopeJSON(t, "evt_r", "organization.suspended", 2, map[string]any{}))
	if err != nil {
		t.Fatal(err)
	}
	outcome, err := process(context.Background(), env)
	if err != nil || outcome != "APPLIED:ORGANIZATION:APPLIED" || len(got) != 1 {
		t.Fatalf("outcome=%q err=%v got=%v", outcome, err, got)
	}
	env, _ = Decode(envelopeJSON(t, "evt_s", "invoice.paid", 2, map[string]any{}))
	outcome, err = process(context.Background(), env)
	if err != nil || outcome != "IGNORED:NOT_ELIGIBILITY_EVENT" || len(got) != 1 {
		t.Fatalf("unrelated outcome=%q err=%v", outcome, err)
	}
}

func TestRedactSensitiveKeepsIdentityDropsPayload(t *testing.T) {
	env, err := Decode(envelopeJSON(t, "evt_x", "provider_membership.activated", 1, map[string]any{"phone": "+2348000000000"}))
	if err != nil {
		t.Fatal(err)
	}
	env.Metadata.RetentionClass = "personal"
	red := RedactSensitive(env)
	if string(red.Data) != `{}` || red.Actor.ID != "" || red.EventID != "evt_x" || red.Aggregate.Version != 1 {
		t.Fatalf("redacted %+v", red)
	}
	env.Metadata.RetentionClass = "operational"
	if kept := RedactSensitive(env); string(kept.Data) == `{}` {
		t.Fatal("operational internal data must be kept")
	}
}
