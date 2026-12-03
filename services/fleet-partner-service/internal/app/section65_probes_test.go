package app

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/serviceauth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

func failing(context.Context) error { return errors.New("secret-detail postgres://user:pw@host") }
func passing(context.Context) error { return nil }

func decode(t *testing.T, resp *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(resp.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode %s: %v", resp.Body.String(), err)
	}
	return body
}

func TestSection65HealthzIsLivenessOnly(t *testing.T) {
	router := buildTestRouter(t, nil, ReadyCheck{Name: "postgres", Check: failing})
	resp := do(router, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if resp.Code != http.StatusOK || decode(t, resp)["status"] != "ok" {
		t.Fatalf("healthz = %d %s (must never touch a dependency)", resp.Code, resp.Body.String())
	}
}

func TestSection65ReadyzStates(t *testing.T) {
	cases := []struct {
		name   string
		checks []ReadyCheck
		code   int
		status string
	}{
		{"all healthy", []ReadyCheck{{Name: "postgres", Check: passing}}, 200, "ready"},
		{"non-critical failing", []ReadyCheck{{Name: "postgres", Check: passing}, {Name: "outbox_publisher", NonCritical: true, Check: failing}}, 200, "degraded"},
		{"critical failing", []ReadyCheck{{Name: "postgres", Check: failing}, {Name: "outbox_publisher", NonCritical: true, Check: failing}}, 503, "not_ready"},
	}
	for _, tc := range cases {
		router := buildTestRouter(t, nil, tc.checks...)
		resp := do(router, httptest.NewRequest(http.MethodGet, "/readyz", nil))
		body := decode(t, resp)
		if resp.Code != tc.code || body["status"] != tc.status {
			t.Errorf("%s: %d %v", tc.name, resp.Code, body)
		}
		if strings.Contains(resp.Body.String(), "secret-detail") || strings.Contains(resp.Body.String(), "postgres://") {
			t.Errorf("%s: readyz leaks error detail: %s", tc.name, resp.Body.String())
		}
	}
}

func TestSection65ReadyUnchangedByReadyzOnlyChecks(t *testing.T) {
	router := buildTestRouter(t, nil,
		ReadyCheck{Name: "postgres", Check: passing},
		ReadyCheck{Name: "dependency:payment-wallet-service", NonCritical: true, ReadyzOnly: true, Check: failing},
	)
	if resp := do(router, httptest.NewRequest(http.MethodGet, "/ready", nil)); resp.Code != http.StatusOK {
		t.Fatalf("/ready must ignore readyz-only checks: %d", resp.Code)
	}
	resp := do(router, httptest.NewRequest(http.MethodGet, "/readyz", nil))
	if resp.Code != http.StatusOK || decode(t, resp)["status"] != "degraded" {
		t.Fatalf("/readyz = %d %s", resp.Code, resp.Body.String())
	}
	// /ready still fails closed on a NonCritical check it evaluates.
	router = buildTestRouter(t, nil, ReadyCheck{Name: "outbox_backlog", NonCritical: true, Check: failing})
	if resp := do(router, httptest.NewRequest(http.MethodGet, "/ready", nil)); resp.Code != http.StatusServiceUnavailable {
		t.Fatalf("/ready must keep failing closed: %d", resp.Code)
	}
}

func TestSection65VersionWithoutSchemaSource(t *testing.T) {
	gin.SetMode(gin.TestMode)
	router := BuildRouter(Options{Config: testConfig(), Metrics: observability.NewMetrics(), Build: BuildInfo{Version: "v9"}})
	body := decode(t, do(router, httptest.NewRequest(http.MethodGet, "/version", nil)))
	if body["version"] != "v9" || body["commit"] != "unknown" || body["schemaVersion"] != "unknown" || body["service"] != config.ServiceName {
		t.Fatalf("version = %v", body)
	}
}

func TestSection65ResolveBuildInfoPrefersConfig(t *testing.T) {
	info := ResolveBuildInfo(config.Config{AppEnv: "staging", BuildVersion: "2.0.0", BuildCommit: "deadbeef", BuildTime: "t"})
	if info.Version != "2.0.0" || info.Commit != "deadbeef" || info.BuildTime != "t" || info.Environment != "staging" {
		t.Fatalf("info = %+v", info)
	}
	if fallback := ResolveBuildInfo(config.Config{}); fallback.Version == "" || fallback.Commit == "" {
		t.Fatalf("fallback must never be empty: %+v", fallback)
	}
}

func TestSection65DependencyStatusRequiresServiceAuth(t *testing.T) {
	gin.SetMode(gin.TestMode)
	router := BuildRouter(Options{
		Config:      testConfig(),
		Metrics:     observability.NewMetrics(),
		TokenSigner: auth.NewTokenSigner(testAccessSecret),
		Verifier:    serviceauth.NewVerifier(serviceauth.Secrets{"admin-backoffice-service": testServiceSecret}, 5*time.Minute),
		Resolver:    staticResolver{},
		DependencyStatus: func() []platformclients.DependencyStatus {
			return []platformclients.DependencyStatus{{Name: "payment-wallet-service", Configured: true, CircuitState: "OPEN", LastErrorClass: "transient"}}
		},
	})
	const path = "/internal/fleet-partner/v1/status/dependencies"
	if resp := do(router, httptest.NewRequest(http.MethodGet, path, nil)); resp.Code != http.StatusUnauthorized {
		t.Fatalf("unsigned = %d", resp.Code)
	}
	req := httptest.NewRequest(http.MethodGet, path, nil)
	req.Header.Set("Authorization", "Bearer "+corporateToken(t))
	if resp := do(router, req); resp.Code != http.StatusUnauthorized {
		t.Fatalf("corporate token = %d", resp.Code)
	}
	req = httptest.NewRequest(http.MethodGet, path, nil)
	if err := serviceauth.SignRequest(req, "admin-backoffice-service", testServiceSecret, nil, time.Now()); err != nil {
		t.Fatal(err)
	}
	resp := do(router, req)
	if resp.Code != http.StatusOK {
		t.Fatalf("signed = %d %s", resp.Code, resp.Body.String())
	}
	data := assertSuccessEnvelope(t, resp)["data"].(map[string]any)
	deps := data["dependencies"].([]any)
	first := deps[0].(map[string]any)
	if first["name"] != "payment-wallet-service" || first["circuitState"] != "OPEN" || first["configured"] != true {
		t.Fatalf("dependencies = %v", deps)
	}
}
