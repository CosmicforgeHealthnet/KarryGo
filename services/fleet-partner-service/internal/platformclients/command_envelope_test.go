package platformclients

import (
	"context"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

func TestCommandEnvelopeHeadersOnWritesOnlyAndStableAcrossRetries(t *testing.T) {
	var mu sync.Mutex
	var seen []http.Header
	calls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		seen = append(seen, r.Header.Clone())
		calls++
		if r.Method == http.MethodPost && calls == 1 {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		_, _ = w.Write([]byte(`{}`))
	}))
	defer server.Close()
	client := New(Options{ServiceName: "driver-hauling-service", BaseURL: server.URL, Secret: []byte("s"),
		Metrics: observability.NewMetrics(), RetryBackoffBase: time.Millisecond, RetryBackoffMax: time.Millisecond})
	ctx := tenant.Into(context.Background(), tenant.Context{OrganizationID: "org_1", ActorType: tenant.ActorTypeOrganizationUser,
		ActorID: "stf_9", RequestID: "req_7", CorrelationID: "cor_7"})
	if err := client.Do(ctx, CallMeta{IdempotencyKey: "idem-1", ResourceVersion: 4}, http.MethodPost, "/x", map[string]any{"a": 1}, nil); err != nil {
		t.Fatal(err)
	}
	if len(seen) != 2 {
		t.Fatalf("calls = %d, want a retry", len(seen))
	}
	first, second := seen[0], seen[1]
	if first.Get(HeaderCommandID) == "" || first.Get(HeaderCommandID) != second.Get(HeaderCommandID) {
		t.Fatalf("command id must exist and be stable across retries: %q %q", first.Get(HeaderCommandID), second.Get(HeaderCommandID))
	}
	if first.Get(HeaderActorType) != "staff" || first.Get(HeaderActorID) != "stf_9" || first.Get(HeaderResourceVersion) != "4" ||
		first.Get("X-Request-ID") != "req_7" || first.Get(HeaderCommandSchemaVersion) != "1" || first.Get(HeaderCommandExpiresAt) == "" {
		t.Fatalf("envelope headers = %v", first)
	}
	seen = nil
	if err := client.Do(ctx, CallMeta{}, http.MethodGet, "/y", nil, nil); err != nil {
		t.Fatal(err)
	}
	if seen[0].Get(HeaderCommandID) != "" {
		t.Fatal("reads carry no command envelope")
	}
}

func TestReadAndWriteTimeoutsAreSeparate(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(150 * time.Millisecond)
		_, _ = w.Write([]byte(`{}`))
	}))
	defer server.Close()
	client := New(Options{ServiceName: "x", BaseURL: server.URL, Secret: []byte("s"), Metrics: observability.NewMetrics(),
		ReadTimeout: 50 * time.Millisecond, WriteTimeout: time.Second, MaxRetries: 1, RetryBackoffBase: time.Millisecond})
	if err := client.Do(context.Background(), CallMeta{}, http.MethodGet, "/r", nil, nil); err == nil {
		t.Fatal("a read slower than the read timeout must fail")
	}
	if err := client.Do(context.Background(), CallMeta{}, http.MethodPost, "/w", map[string]any{}, nil); err != nil {
		t.Fatalf("a write within the write timeout must succeed: %v", err)
	}
}
