package integration_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/realtime"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

type fakeNotification struct {
	mu       sync.Mutex
	calls    []string
	members  map[string]int
	publish  []map[string]any
	verifier *serviceauth.Verifier
	t        *testing.T
}

func (f *fakeNotification) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	caller, err := f.verifier.VerifyRequest(r)
	if err != nil || caller != "fleet-partner-service" {
		f.t.Errorf("unsigned call: caller=%q err=%v", caller, err)
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	raw, _ := io.ReadAll(r.Body)
	var body map[string]any
	_ = json.Unmarshal(raw, &body)
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, r.Method+" "+r.URL.Path)
	switch {
	case r.URL.Path == "/api/v1/notifications/realtime/token":
		_, _ = w.Write([]byte(`{"success":true,"data":{"token":"tok-` + body["recipient_id"].(string) + `","expires_in":900}}`))
	case r.Method == http.MethodPut:
		f.members[r.URL.Path] = len(body["members"].([]any))
		w.WriteHeader(http.StatusOK)
	case r.Method == http.MethodDelete:
		delete(f.members, r.URL.Path)
		w.WriteHeader(http.StatusOK)
	case strings.HasSuffix(r.URL.Path, "/publish"):
		if _, ok := f.members[strings.TrimSuffix(r.URL.Path, "/publish")]; !ok {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		f.publish = append(f.publish, body)
		w.WriteHeader(http.StatusAccepted)
	}
}

func (f *fakeNotification) take() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := f.calls
	f.calls = nil
	return out
}

// TestX4RealtimeAudienceRegistrationAndPublication covers gap 60-8: the
// realtime consumer registers the organization's active staff as a
// notification-service audience only when the staff list changes, publishes
// each delivered event (references only, idempotent by event id), removes
// the audience when no active staff remain, skips backfills, re-registers
// when notification-service lost the audience, and issues staff tokens for
// their own recipient identity.
func TestX4RealtimeAudienceRegistrationAndPublication(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "X4 Realtime Co", "RC-X4-RT-"+randomHex()[:6])
	first := seedAuditRouteUser(t, pool, org.ID, "")
	second := seedAuditRouteUser(t, pool, org.ID, "")
	secret := []byte("fleet-to-notification-x4")
	fake := &fakeNotification{members: map[string]int{}, t: t,
		verifier: serviceauth.NewVerifier(serviceauth.Secrets{"fleet-partner-service": secret}, time.Minute)}
	server := httptest.NewServer(fake)
	defer server.Close()
	notifier := &realtime.Notifier{BaseURL: server.URL, Secret: secret}
	deliverer := events.RoutingDeliverer{Default: failingDeliverer{t}, Routes: map[string]events.Deliverer{
		realtime.ConsumerName: &realtime.Deliverer{Pool: pool, Notifier: notifier}}}
	audiencePath := "/api/v1/notifications/realtime/audiences/" + realtime.AudienceKey(org.ID)

	var active int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_organization_users WHERE organization_id=$1 AND status='ACTIVE'`, org.ID).Scan(&active); err != nil {
		t.Fatal(err)
	}
	deliver := func(backfill bool) events.DeliveryResult {
		t.Helper()
		envelope, err := events.NewEnvelope("assignment.created.v1", 1, "assignment", ids.New("asn"), 1, org.ID, "cor-x4", map[string]any{"status": "OFFERED"}, false)
		if err != nil {
			t.Fatal(err)
		}
		stored, _ := json.Marshal(envelope)
		return deliverer.Deliver(ctx, events.Delivery{Consumer: realtime.ConsumerName, EventID: envelope.EventID,
			EventType: envelope.EventType, OrganizationID: org.ID, StoredEnvelope: stored, Backfill: backfill})
	}

	if r := deliver(false); !r.Accepted {
		t.Fatalf("first delivery = %+v", r)
	}
	if calls := fake.take(); len(calls) != 2 || calls[0] != "PUT "+audiencePath || calls[1] != "POST "+audiencePath+"/publish" {
		t.Fatalf("first calls = %v", calls)
	}
	if fake.members[audiencePath] != active {
		t.Fatalf("registered %d members, want %d", fake.members[audiencePath], active)
	}
	data := fake.publish[0]["data"].(map[string]any)
	if fake.publish[0]["idempotency_key"] == "" || data["organizationId"] != org.ID || data["aggregateType"] != "assignment" || data["status"] != nil {
		t.Fatalf("publication = %v", fake.publish[0])
	}
	// Unchanged staff: publish only.
	if r := deliver(false); !r.Accepted {
		t.Fatalf("second delivery = %+v", r)
	}
	if calls := fake.take(); len(calls) != 1 {
		t.Fatalf("second calls = %v", calls)
	}
	// Backfill: nothing.
	if r := deliver(true); !r.Accepted || len(fake.take()) != 0 {
		t.Fatal("backfill must not publish")
	}
	// Staff change: re-register.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_organization_users SET status='SUSPENDED' WHERE id=$1`, first); err != nil {
		t.Fatal(err)
	}
	deliver(false)
	if calls := fake.take(); len(calls) != 2 || fake.members[audiencePath] != active-1 {
		t.Fatalf("after staff change calls=%v members=%d", calls, fake.members[audiencePath])
	}
	// notification-service lost the audience: retryable, then re-registered.
	delete(fake.members, audiencePath)
	if r := deliver(false); r.Accepted || r.Permanent {
		t.Fatalf("lost audience = %+v", r)
	}
	fake.take()
	if r := deliver(false); !r.Accepted || fake.members[audiencePath] != active-1 {
		t.Fatalf("re-register = %+v members=%d", r, fake.members[audiencePath])
	}
	fake.take()
	// No active staff: the audience is removed and nothing is published.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_organization_users SET status='SUSPENDED' WHERE organization_id=$1`, org.ID); err != nil {
		t.Fatal(err)
	}
	if r := deliver(false); !r.Accepted {
		t.Fatalf("no staff delivery = %+v", r)
	}
	if calls := fake.take(); len(calls) != 1 || calls[0] != "DELETE "+audiencePath {
		t.Fatalf("removal calls = %v", calls)
	}
	var removed bool
	if err := pool.QueryRow(ctx, `SELECT removed_at IS NOT NULL FROM fleet_partner_realtime_audiences WHERE organization_id=$1`, org.ID).Scan(&removed); err != nil || !removed {
		t.Fatalf("removed=%v err=%v", removed, err)
	}

	token, expires, err := notifier.Token(ctx, second)
	if err != nil || token != "tok-"+second || expires != 900 {
		t.Fatalf("token=%q expires=%d err=%v", token, expires, err)
	}
}

type failingDeliverer struct{ t *testing.T }

func (f failingDeliverer) Deliver(context.Context, events.Delivery) events.DeliveryResult {
	f.t.Error("realtime delivery must not reach the HTTP deliverer")
	return events.DeliveryResult{}
}
