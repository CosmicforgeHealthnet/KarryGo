package platformclients

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// Section 66 PROV-003: an owning service (Hauling) that classifies an
// email+phone lookup as split_match is answered as CONFLICT, whatever its
// legacy outcome field says, and no provider identity is carried forward.
func TestSection66_PROV003_SplitMatchClassificationIsAConflict(t *testing.T) {
	for _, tc := range []struct {
		name, body, wantOutcome, wantProvider string
	}{
		{"split match reported as MATCHED", `{"success":true,"data":{"outcome":"MATCHED","matchClassification":"split_match","providerId":"prv_a","serviceCategory":"HAULING","sourceVersion":3}}`, ProviderResolveConflict, ""},
		{"split match reported as CONFLICT", `{"success":true,"data":{"outcome":"CONFLICT","matchClassification":"split_match","serviceCategory":"HAULING"}}`, ProviderResolveConflict, ""},
		{"single match stays a match", `{"success":true,"data":{"outcome":"MATCHED","matchClassification":"single_match","providerId":"prv_a","serviceCategory":"HAULING","sourceVersion":3}}`, ProviderResolveMatched, "prv_a"},
		{"no classification keeps the legacy outcome", `{"success":true,"data":{"outcome":"NOT_FOUND","serviceCategory":"DISPATCH"}}`, ProviderResolveNotFound, ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Method != http.MethodPost || r.URL.Path != HaulingManagedProviderBase+"/providers/resolve" {
					w.WriteHeader(http.StatusNotFound)
					return
				}
				w.Header().Set("Content-Type", "application/json")
				_, _ = w.Write([]byte(tc.body))
			}))
			defer server.Close()
			client := NewManagedProviderClient(Options{BaseURL: server.URL, Secret: []byte("secret"), Timeout: 2 * time.Second},
				HaulingManagedProviderBase, CategoryHauling)
			resolution, err := client.Resolve(context.Background(), CallMeta{RequestID: "req"},
				ProviderResolveRequest{EmailNormalized: "ada@example.test", PhoneE164: "+2348031234567"})
			if err != nil {
				t.Fatalf("resolve: %v", err)
			}
			if resolution.Outcome != tc.wantOutcome || resolution.ProviderID != tc.wantProvider {
				t.Fatalf("resolution = %+v, want outcome %s provider %q", resolution, tc.wantOutcome, tc.wantProvider)
			}
		})
	}
}
