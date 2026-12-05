package handover

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestVendorOwnedReturnResolvesCurrentChallenge(t *testing.T) {
	for _, tc := range []struct {
		name, reference, method            string
		readFails, confirmFails, wantError bool
	}{
		{name: "OTP without reference", method: "OTP"},
		{name: "QR without reference", method: "QR"},
		{name: "current reference", reference: "vho_current", method: "OTP"},
		{name: "legacy evidence is not a challenge", reference: "rider-evidence", method: "OTP"},
		{name: "stale challenge", reference: "vho_stale", method: "OTP", wantError: true},
		{name: "failed observation", method: "OTP", readFails: true, wantError: true},
		{name: "rejected credential", method: "OTP", confirmFails: true, wantError: true},
		{name: "invalid method", method: "OTHER", wantError: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			binding := Binding{Authority: "VENDOR_OWN_DELIVERY", MissionRef: "mission", FulfilmentRef: "fulfilment", BusinessID: "business", BranchID: "branch", ProviderRef: "rider", ReceiverRef: "customer", ManifestRef: "manifest", ManifestVersion: 2}
			confirms, reads := 0, 0
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				const base = "/api/v1/internal/commerce/vendor-owned/missions"
				w.Header().Set("Content-Type", "application/json")
				switch {
				case r.Method == http.MethodPost && r.URL.Path == base:
					_, _ = w.Write([]byte(`{"success":true,"data":{"mission_ref":"mission","handover_ref":"vho_pickup","stage":"PICKUP","status":"CONSUMED","source_version":9}}`))
				case r.Method == http.MethodGet && r.URL.Path == base+"/mission/handover/RETURN":
					reads++
					if tc.readFails {
						w.WriteHeader(http.StatusServiceUnavailable)
						return
					}
					status := "ACTIVE"
					if confirms > 0 {
						status = "CONSUMED"
					}
					_ = json.NewEncoder(w).Encode(map[string]any{"success": true, "data": map[string]any{"mission_ref": "mission", "handover_ref": "vho_current", "stage": "RETURN", "status": status, "source_version": 9 + confirms}})
				case r.Method == http.MethodPost && r.URL.Path == base+"/mission/handover/RETURN/confirm":
					confirms++
					var body map[string]any
					if json.NewDecoder(r.Body).Decode(&body) != nil {
						t.Error("invalid confirmation body")
					}
					if body["challenge_ref"] != "vho_current" || body["provider_ref"] != binding.ProviderRef || body["manifest_ref"] != binding.ManifestRef || body["manifest_version"] != float64(binding.ManifestVersion) || body["method"] != tc.method || body["credential"] != "test-credential" {
						t.Error("confirmation did not preserve the authoritative challenge and mission scope")
					}
					if r.Header.Get("Idempotency-Key") != "return-op" || r.Header.Get("X-Correlation-ID") != "correlation" {
						t.Error("missing operation identity")
					}
					if tc.confirmFails {
						w.WriteHeader(http.StatusConflict)
						return
					}
					_, _ = w.Write([]byte(`{"success":true,"data":{}}`))
				default:
					t.Errorf("unexpected request: %s %s", r.Method, r.URL.Path)
					w.WriteHeader(http.StatusNotFound)
				}
			}))
			defer server.Close()
			client := &VendorOwned{Origin: server.URL, Secret: []byte("test-secret"), Enabled: true}
			got, err := client.ConfirmReturn(context.Background(), binding, tc.reference, tc.method, "test-credential", "return-op", "correlation")
			if tc.wantError {
				if err == nil {
					t.Fatal("expected return verification to fail")
				}
				expectedConfirms := 0
				if tc.confirmFails {
					expectedConfirms = 1
				}
				if confirms != expectedConfirms {
					t.Fatalf("confirmations=%d want=%d", confirms, expectedConfirms)
				}
				return
			}
			if err != nil || got.Status != "CONSUMED" || got.HandoverRef != "vho_current" || got.SourceVersion != 10 || confirms != 1 || reads != 2 {
				t.Fatalf("return result=%+v err=%v confirms=%d reads=%d", got, err, confirms, reads)
			}
		})
	}
}

func TestVendorOwnedReturnRequiresCredentialBeforeRequests(t *testing.T) {
	_, err := (&VendorOwned{}).ConfirmReturn(context.Background(), Binding{}, "", "OTP", "", "op", "corr")
	if !errors.Is(err, ErrInvalid) {
		t.Fatalf("error=%v want invalid credential", err)
	}
}
