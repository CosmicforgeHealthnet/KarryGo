package commercequote

import (
	"context"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestOSRMRoutePreservesPickupOrderAndUsesRoadEvidence(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.URL.Path != "/route/v1/driving/3.3711,6.5095;3.3792,6.5244" || r.URL.Query().Get("overview") != "false" {
			t.Errorf("unexpected road routing request")
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"code":"Ok","data_version":"2026-12-01","waypoints":[{},{}],"routes":[{"distance":3545.2,"duration":327.1,"legs":[{}]}]}`))
	}))
	defer server.Close()
	plan, err := NewHTTPRoutePlanner(server.URL, time.Second, "osrm").Plan(context.Background(), []RoutePoint{{Ref: "kitchen", Latitude: 6.5095, Longitude: 3.3711}, {Ref: "receiver", Latitude: 6.5244, Longitude: 3.3792}}, dispatchcommerce.ModeFastest)
	if err != nil || plan.Provider != "OSRM" || plan.DistanceMeters != 3546 || plan.DurationSeconds != 328 || strings.Join(plan.OrderedRefs, ",") != "kitchen,receiver" || !strings.Contains(plan.EvidenceVersion, "2026-12-01") {
		t.Fatalf("invalid road plan: %+v, %v", plan, err)
	}
}
func TestOSRMRouteFailsClosedOnUnavailableOrInvalidEvidence(t *testing.T) {
	for _, tc := range []struct {
		name, body string
		status     int
	}{
		{"outage", `{}`, 503}, {"no_route", `{"code":"NoRoute"}`, 200},
		{"missing_legs", `{"code":"Ok","waypoints":[{},{}],"routes":[{"distance":100,"duration":20,"legs":[]}]}`, 200},
		{"zero_distance", `{"code":"Ok","waypoints":[{},{}],"routes":[{"distance":0,"duration":20,"legs":[{}]}]}`, 200},
		{"malformed", `not-json`, 200},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer server.Close()
			_, err := NewHTTPRoutePlanner(server.URL, time.Second, "osrm").Plan(context.Background(), []RoutePoint{{Ref: "a", Latitude: 6.5, Longitude: 3.3}, {Ref: "b", Latitude: 6.6, Longitude: 3.4}}, dispatchcommerce.ModeBalanced)
			if !errors.Is(err, ErrRouteServiceUnavailable) {
				t.Fatalf("invalid evidence accepted: %v", err)
			}
		})
	}
	if NewHTTPRoutePlanner("https://example.test", time.Second, "unknown").Configured() {
		t.Fatal("unsupported provider configured")
	}
}
