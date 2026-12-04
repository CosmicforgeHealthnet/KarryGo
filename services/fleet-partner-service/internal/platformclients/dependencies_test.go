package platformclients

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/circuitbreaker"
)

func findDependency(t *testing.T, list []DependencyStatus, name string) DependencyStatus {
	t.Helper()
	for _, d := range list {
		if d.Name == name {
			return d
		}
	}
	t.Fatalf("dependency %s not reported", name)
	return DependencyStatus{}
}

func TestDependenciesReportCircuitErrorAndSuccessWithoutSecrets(t *testing.T) {
	failing := true
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		if failing {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		_, _ = w.Write([]byte(`{}`))
	}))
	defer server.Close()

	const name = "w6-dependency-test-service"
	client := New(Options{
		ServiceName: name, BaseURL: server.URL, Secret: []byte("super-secret-value"),
		Timeout: time.Second, Metrics: observability.NewMetrics(), MaxRetries: 1,
		RetryBackoffBase: time.Millisecond, RetryBackoffMax: time.Millisecond,
		Breaker: circuitbreaker.Config{FailureThreshold: 2, OpenDuration: time.Hour},
	})
	clients := map[string]config.ClientConfig{"w6-unconfigured-service": {}}

	before := findDependency(t, Dependencies(clients), name)
	if !before.Configured || before.CircuitState != "CLOSED" || before.LastErrorAt != nil || before.LastSuccessAt != nil {
		t.Fatalf("initial = %+v", before)
	}
	unconfigured := findDependency(t, Dependencies(clients), "w6-unconfigured-service")
	if unconfigured.Configured {
		t.Fatal("an unconfigured client must report configured=false")
	}

	failing = false
	if err := client.Do(context.Background(), CallMeta{}, http.MethodGet, "/x", nil, nil); err != nil {
		t.Fatal(err)
	}
	failing = true
	for i := 0; i < 2; i++ {
		_ = client.Do(context.Background(), CallMeta{}, http.MethodGet, "/x", nil, nil)
	}
	after := findDependency(t, Dependencies(clients), name)
	if after.CircuitState != "OPEN" || after.LastErrorClass != "transient" || after.LastErrorAt == nil || after.LastSuccessAt == nil {
		t.Fatalf("after failures = %+v", after)
	}
	if !DependencyOpen(name) {
		t.Fatal("DependencyOpen must report the open circuit")
	}
	_ = client.Do(context.Background(), CallMeta{}, http.MethodGet, "/x", nil, nil)
	if findDependency(t, Dependencies(clients), name).LastErrorClass != "circuit_open" {
		t.Fatal("a refused call must record circuit_open")
	}
	raw, _ := json.Marshal(Dependencies(clients))
	if strings.Contains(string(raw), "super-secret-value") || strings.Contains(string(raw), server.URL) {
		t.Fatalf("status leaks a secret or URL: %s", raw)
	}
}
