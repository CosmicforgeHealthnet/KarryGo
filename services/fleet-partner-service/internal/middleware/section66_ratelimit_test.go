package middleware

// Section 66 SEC-006: bursts against auth, export, webhook replay and the
// provider's assignment response each hit the right limiter, and a provider
// safety response is not blocked when an unrelated quota sharing one of its
// dimensions is exhausted.

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ratelimit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/riskregistry"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// section66Router mounts real registry paths behind GlobalRateLimit. The
// identity middleware puts every request in one organization and, for
// internal routes, names the calling service from a header -- the same
// dimensions the production auth middleware supplies.
func section66Router(limiter ratelimit.Limiter, routes map[string]string) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(respond.ErrorHandler())
	router.Use(func(c *gin.Context) {
		if strings.HasPrefix(c.FullPath(), "/fleet-partner/") {
			c.Set(TenantContextKey, tenant.Context{OrganizationID: "org_s66", OrganizationUserID: "ousr_s66",
				ActorType: tenant.ActorTypeOrganizationUser, ActorID: "ousr_s66"})
		}
		if caller := c.GetHeader("X-Test-Caller"); caller != "" {
			c.Set(ServiceCallerKey, caller)
		}
		c.Next()
	})
	for path, method := range routes {
		router.Handle(method, path, GlobalRateLimit(limiter, nil), func(c *gin.Context) { c.Status(http.StatusOK) })
	}
	return router
}

func section66Call(router *gin.Engine, method, path, caller string) int {
	req := httptest.NewRequest(method, path, nil)
	req.RemoteAddr = "10.0.0.7:4000" // every caller behind one gateway address
	if caller != "" {
		req.Header.Set("X-Test-Caller", caller)
	}
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	return rec.Code
}

// burstUntilLimited sends requests until the first 429 and returns how many
// were allowed.
func burstUntilLimited(t *testing.T, router *gin.Engine, method, path, caller string, max int) int {
	t.Helper()
	for i := 0; i < max; i++ {
		if code := section66Call(router, method, path, caller); code == http.StatusTooManyRequests {
			return i
		} else if code != http.StatusOK {
			t.Fatalf("%s %s request %d = %d", method, path, i+1, code)
		}
	}
	t.Fatalf("%s %s was never rate limited after %d requests", method, path, max)
	return max
}

func TestSection66_SEC006_BurstsHitTheirOwnClassLimit(t *testing.T) {
	limiter := ratelimit.NewMemoryLimiter()
	router := section66Router(limiter, map[string]string{
		"/fleet-partner/v1/auth/sign-in/start":                                  http.MethodPost,
		"/fleet-partner/v1/exports":                                             http.MethodPost,
		"/fleet-partner/v1/integrations/webhook-deliveries/:id/replay":          http.MethodPost,
		"/internal/fleet-partner/v1/assignments/:assignmentId/provider-decline": http.MethodPost,
	})
	cases := []struct {
		name, path, caller string
		want               int
	}{
		{"auth start (SENSITIVE)", "/fleet-partner/v1/auth/sign-in/start", "", ratelimit.DefaultRiskRules[ratelimit.RiskSensitive].Limit},
		{"export create (HIGH_RISK)", "/fleet-partner/v1/exports", "", ratelimit.DefaultRiskRules[ratelimit.RiskHighRisk].Limit},
		{"webhook delivery replay (HIGH_RISK)", "/fleet-partner/v1/integrations/webhook-deliveries/wd_1/replay", "", 0},
		{"provider assignment response", "/internal/fleet-partner/v1/assignments/asg_1/provider-decline", "driver-hauling-service", ratelimit.ProviderSafetyResponseRule.Limit},
	}
	for _, tc := range cases {
		got := burstUntilLimited(t, router, http.MethodPost, tc.path, tc.caller, 2000)
		if tc.name == "webhook delivery replay (HIGH_RISK)" {
			// Same HIGH_RISK class and organization as the export create
			// above: they share the organization's HIGH_RISK budget, which
			// the export burst already spent.
			if got != 0 {
				t.Fatalf("%s: %d allowed after the organization's HIGH_RISK budget was spent, want 0", tc.name, got)
			}
			continue
		}
		if got != tc.want {
			t.Fatalf("%s: burst allowed %d, want the class limit %d", tc.name, got, tc.want)
		}
	}
}

// TestSection66_SEC006_ProviderSafetyResponseNotBlockedByUnrelatedQuota
// exhausts every quota a provider decline could share a dimension with --
// the INTERNAL_SERVICE budget of the gateway IP (via another internal caller's
// replay storm), and the organization's HIGH_RISK and SENSITIVE budgets (via
// exports and auth) -- and then proves the provider can still accept,
// decline and acknowledge on every provider response route.
func TestSection66_SEC006_ProviderSafetyResponseNotBlockedByUnrelatedQuota(t *testing.T) {
	limiter := ratelimit.NewMemoryLimiter()
	routes := map[string]string{
		"/internal/fleet-partner/v1/operations/outbox/replay": http.MethodPost,
		"/fleet-partner/v1/exports":                           http.MethodPost,
		"/fleet-partner/v1/auth/sign-in/start":                http.MethodPost,
	}
	for _, key := range riskregistry.ProviderSafetyResponses() {
		method, path, _ := strings.Cut(key, " ")
		routes[path] = method
	}
	router := section66Router(limiter, routes)

	// Another internal caller behind the same gateway IP exhausts the
	// INTERNAL_SERVICE budget of that IP.
	burstUntilLimited(t, router, http.MethodPost, "/internal/fleet-partner/v1/operations/outbox/replay", "admin-backoffice-service", 5000)
	burstUntilLimited(t, router, http.MethodPost, "/fleet-partner/v1/exports", "", 100)
	burstUntilLimited(t, router, http.MethodPost, "/fleet-partner/v1/auth/sign-in/start", "", 100)

	for _, key := range riskregistry.ProviderSafetyResponses() {
		method, path, _ := strings.Cut(key, " ")
		concrete := strings.NewReplacer(":assignmentId", "asg_s66", ":offerId", "off_s66").Replace(path)
		if code := section66Call(router, method, concrete, "driver-taxi-service"); code != http.StatusOK {
			t.Fatalf("%s after unrelated quotas were exhausted = %d, want 200", key, code)
		}
	}
	// The unrelated internal route is still limited: the exemption is a
	// separate bucket, not an unlimited path.
	if code := section66Call(router, http.MethodPost, "/internal/fleet-partner/v1/operations/outbox/replay", "driver-taxi-service"); code != http.StatusTooManyRequests {
		t.Fatalf("outbox replay from the exhausted IP = %d, want 429", code)
	}
}

// TestSection66_SEC006_ProviderSafetyResponseBucketIsStillBounded proves the
// separate bucket is finite.
func TestSection66_SEC006_ProviderSafetyResponseBucketIsStillBounded(t *testing.T) {
	original := ratelimit.ProviderSafetyResponseRule
	ratelimit.ProviderSafetyResponseRule = ratelimit.Rule{Limit: 3, Window: time.Minute}
	defer func() { ratelimit.ProviderSafetyResponseRule = original }()
	router := section66Router(ratelimit.NewMemoryLimiter(), map[string]string{
		"/internal/fleet-partner/v1/marketplace-offers/:offerId/provider-decline": http.MethodPost,
	})
	if got := burstUntilLimited(t, router, http.MethodPost, "/internal/fleet-partner/v1/marketplace-offers/off_1/provider-decline", "driver-dispatch-delivery-service", 10); got != 3 {
		t.Fatalf("provider response bucket allowed %d, want 3", got)
	}
}

// TestSection66_SEC006_ProviderSafetyRoutesAreRegistered keeps the exemption
// list honest: every entry is a real, classified route.
func TestSection66_SEC006_ProviderSafetyRoutesAreRegistered(t *testing.T) {
	routes := riskregistry.ProviderSafetyResponses()
	if len(routes) < 7 {
		t.Fatalf("provider safety response routes = %d", len(routes))
	}
	for _, key := range routes {
		method, path, _ := strings.Cut(key, " ")
		if _, ok := riskregistry.Lookup(method, path); !ok {
			t.Fatalf("%s is exempted but not a registered route", key)
		}
	}
}
