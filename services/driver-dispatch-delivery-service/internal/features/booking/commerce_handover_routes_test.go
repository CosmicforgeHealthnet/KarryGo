package booking

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"

	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
	"github.com/gin-gonic/gin"
)

func TestCommerceDeliveryCodeRoutesRequireCustomerAuth(t *testing.T) {
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	repo := newFakeRepo()
	service := newTestService(repo, &fakeBroadcast{repo: repo}, &fakeTrips{}, &fakeLive{}, &fakePayments{})
	RegisterRoutes(engine, sharedauth.NewTokenSigner([]byte("test-customer-token-secret")), NewHandler(service, nil))

	routes := map[string]bool{}
	for _, route := range engine.Routes() {
		routes[route.Method+" "+route.Path] = true
	}
	for _, route := range []string{
		"GET /api/v1/customer/dispatch/commerce-missions/:missionRef/verification-code",
		"POST /api/v1/customer/dispatch/commerce-missions/:missionRef/verification-code/resend",
	} {
		if !routes[route] {
			t.Fatalf("missing route %s", route)
		}
	}

	raw, err := os.ReadFile("../../../docs/openapi/receiver-secure-credential.openapi.json")
	if err != nil {
		t.Fatal(err)
	}
	var spec struct {
		Paths map[string]map[string]any `json:"paths"`
	}
	if err := json.Unmarshal(raw, &spec); err != nil {
		t.Fatal(err)
	}
	if spec.Paths["/api/v1/customer/dispatch/commerce-missions/{missionRef}/verification-code"]["get"] == nil ||
		spec.Paths["/api/v1/customer/dispatch/commerce-missions/{missionRef}/verification-code/resend"]["post"] == nil {
		t.Fatal("Commerce delivery code routes missing from OpenAPI")
	}

	response := httptest.NewRecorder()
	engine.ServeHTTP(response, httptest.NewRequest(http.MethodGet,
		"/api/v1/customer/dispatch/commerce-missions/dcm_private/verification-code?step=delivery", nil))
	if response.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous code read status=%d", response.Code)
	}
}
