package vendorownedhandover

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

func TestOpenAPIContainsEveryVendorOwnedAuthorityRoute(t *testing.T) {
	raw, err := os.ReadFile("../../../docs/openapi/vendor-owned-secure-handover.openapi.json")
	if err != nil {
		t.Fatal(err)
	}
	var spec struct {
		Paths      map[string]map[string]any `json:"paths"`
		Components struct {
			Parameters map[string]struct {
				Schema struct {
					Enum []string `json:"enum"`
				} `json:"schema"`
			} `json:"parameters"`
		} `json:"components"`
	}
	if err = json.Unmarshal(raw, &spec); err != nil {
		t.Fatal(err)
	}
	stages := spec.Components.Parameters["Stage"].Schema.Enum
	if len(stages) != 3 || stages[0] != "PICKUP" || stages[1] != "DELIVERY" || stages[2] != "RETURN" {
		t.Fatalf("handover stages=%v want PICKUP, DELIVERY, RETURN", stages)
	}
	expected := map[string]string{"/missions": "post", "/missions/{missionRef}/returns": "post", "/missions/{missionRef}/handover/{stage}": "get", "/missions/{missionRef}/handover/{stage}/confirm": "post", "/missions/{missionRef}/handover/{stage}/resend": "post", "/missions/{missionRef}/reassignments": "post", "/missions/{missionRef}/receiver-changes": "post", "/missions/{missionRef}/cancellations": "post", "/missions/{missionRef}/provider-credentials/{stage}/{challengeRef}": "get"}
	if len(spec.Paths) != len(expected) {
		t.Fatalf("paths=%d want=%d", len(spec.Paths), len(expected))
	}
	for path, method := range expected {
		if spec.Paths[path] == nil || spec.Paths[path][method] == nil {
			t.Fatalf("missing %s %s", method, path)
		}
	}
}

func TestReceiverCredentialRouteIsMountedAndDocumented(t *testing.T) {
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	engine.Use(httpx.ErrorHandler())
	RegisterReceiverCredentialRead(engine, NewHandler(NewService(&Repository{}, Policy{Enabled: true})), sharedauth.NewTokenSigner([]byte("test-customer-secret")))
	const paths = "/api/v1/customer/vendor-owned/missions/{missionRef}/handover/delivery"
	expectedRoutes := map[string]bool{
		"/api/v1/customer/vendor-owned/missions/:missionRef/handover/delivery/credential":               false,
		"/api/v1/customer/vendor-owned/missions/:missionRef/handover/delivery/:challengeRef/credential": false,
	}
	for _, route := range engine.Routes() {
		if route.Method == http.MethodGet {
			if _, ok := expectedRoutes[route.Path]; ok {
				expectedRoutes[route.Path] = true
			}
		}
	}
	for route, found := range expectedRoutes {
		if !found {
			t.Errorf("receiver credential route %s is not mounted", route)
		}
	}
	raw, err := os.ReadFile("../../../docs/openapi/receiver-secure-credential.openapi.json")
	if err != nil {
		t.Fatal(err)
	}
	var spec struct {
		Paths map[string]map[string]any `json:"paths"`
	}
	if err = json.Unmarshal(raw, &spec); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{
		paths + "/credential",
		paths + "/{challengeRef}/credential",
	} {
		if spec.Paths[path]["get"] == nil {
			t.Errorf("receiver credential route %s missing from OpenAPI", path)
		}
	}
	response := httptest.NewRecorder()
	engine.ServeHTTP(response, httptest.NewRequest(http.MethodGet, "/api/v1/customer/vendor-owned/missions/mission/handover/delivery/credential", nil))
	if response.Code != http.StatusUnauthorized {
		t.Fatalf("anonymous credential read status=%d", response.Code)
	}
}
