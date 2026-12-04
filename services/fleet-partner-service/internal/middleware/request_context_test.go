package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
)

func TestSecurityDenialFamily(t *testing.T) {
	cases := []struct {
		route  string
		status int
		code   string
		want   string
	}{
		{"/fleet-partner/v1/orders", 401, "unauthorized", "authentication"},
		{"/fleet-partner/v1/orders", 401, "session_revoked", "session"},
		{"/internal/fleet-partner/v1/meta", 401, "unauthorized", "service_auth"},
		{"/fleet-partner/v1/orders", 403, "STEP_UP_REQUIRED", "step_up"},
		{"/fleet-partner/v1/orders", 403, "organization_not_eligible", "tenant_scope"},
		{"/fleet-partner/v1/orders", 403, "branch_access_denied", "branch_scope"},
		{"/internal/fleet-partner/v1/x", 403, "nonce_replayed", "replay"},
		{"/internal/fleet-partner/v1/x", 403, "forbidden", "service_scope"},
		{"/fleet-partner/v1/orders", 403, "forbidden", "authorization"},
		{"/fleet-partner/v1/orders", 429, "rate_limited", "rate_limited"},
		{"/fleet-partner/v1/orders", 404, "not_found", ""},
		{"/fleet-partner/v1/orders", 200, "", ""},
	}
	for _, tc := range cases {
		if got := SecurityDenialFamily(tc.route, tc.status, tc.code); got != tc.want {
			t.Errorf("%s %d %s = %q, want %q", tc.route, tc.status, tc.code, got, tc.want)
		}
	}
}

func TestResourceFromRoute(t *testing.T) {
	params := map[string]string{"organizationId": "org_1", "membershipId": "mem_2", "id": "whk_3", "class": "x"}
	get := func(k string) string { return params[k] }
	cases := []struct{ route, typ, id string }{
		{"/fleet-partner/v1/organizations/:organizationId/providers/:membershipId", "membership", "mem_2"},
		{"/fleet-partner/v1/organizations/:organizationId", "organization", "org_1"},
		{"/fleet-partner/v1/integrations/webhooks/:id/rotate-secret", "webhooks", "whk_3"},
		{"/fleet-partner/v1/retention-policies/:class", "", ""},
		{"/fleet-partner/v1/orders", "", ""},
		{"/fleet-partner/v1/things/:thingId", "", ""},
	}
	for _, tc := range cases {
		typ, id := ResourceFromRoute(tc.route, get)
		if typ != tc.typ || id != tc.id {
			t.Errorf("%s = (%q,%q), want (%q,%q)", tc.route, typ, id, tc.typ, tc.id)
		}
	}
}

func TestRequestLoggerCountsSecurityDenials(t *testing.T) {
	gin.SetMode(gin.TestMode)
	metrics := observability.NewMetrics()
	router := gin.New()
	router.Use(RequestLogger(config.Config{AppEnv: "test"}, metrics))
	router.Use(respond.ErrorHandler())
	router.GET("/fleet-partner/v1/orders/:orderId", func(c *gin.Context) {
		respond.Error(c, apperrors.Forbidden("no", nil))
	})
	for i := 0; i < 2; i++ {
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/fleet-partner/v1/orders/ord_1", nil))
		if rec.Code != http.StatusForbidden {
			t.Fatalf("status = %d", rec.Code)
		}
	}
	if got := metrics.CounterValue("fleet_partner_security_denials_total",
		map[string]string{"reason_family": "authorization", "route_class": "corporate"}); got != 2 {
		t.Fatalf("denials = %v", got)
	}
	if metrics.DurationCount("fleet_partner_http_request_duration",
		map[string]string{"method": "GET", "route": "/fleet-partner/v1/orders/:orderId"}) != 2 {
		t.Fatal("latency histogram not observed")
	}
}
