package handover

import (
	"context"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
	"cosmicforge/logistics/shared/go/serviceauth"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestDispatchCommercePickupVerifiesNativeAuthority(t *testing.T) {
	for _, scenario := range []string{"valid", "wrong_code", "foreign_stop", "foreign_manifest", "foreign_mission", "unpersisted"} {
		t.Run(scenario, func(t *testing.T) {
			b := Binding{Authority: "DISPATCH", MissionRef: "dcm_test", FulfilmentRef: "cvm_test", StopRef: "stop", ManifestRef: "manifest", ManifestVersion: 3}
			mission := dispatchcommerce.Mission{MissionRef: b.MissionRef, Version: 5, Stops: []dispatchcommerce.StopView{{StopRef: b.StopRef, ManifestRef: b.ManifestRef, ManifestVersion: 3, HandoverStatus: "ISSUED"}}}
			posts, reads := 0, 0
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				caller, err := serviceauth.NewVerifier(serviceauth.Secrets{"vendor-service": []byte("test-secret")}, time.Minute).VerifyRequest(r)
				if err != nil || caller != "vendor-service" {
					t.Error("unsigned authority request")
					w.WriteHeader(401)
					return
				}
				expected := "/api/v1/internal/dispatch/v1/commerce/missions/dcm_test"
				if r.Method == http.MethodPost {
					posts++
					if r.URL.Path != expected+"/stops/stop/verify-pickup" {
						t.Error("incorrect native verification path")
					}
					var input dispatchcommerce.PickupVerificationRequest
					if json.NewDecoder(r.Body).Decode(&input) != nil || input.OperationRef != "operation" || r.Header.Get("Idempotency-Key") != input.OperationRef || input.Code != "test-otp" || input.ExpectedVersion != 5 {
						t.Error("incorrect credential relay")
					}
					if scenario == "wrong_code" {
						w.WriteHeader(422)
						_, _ = w.Write([]byte(`{"success":false}`))
						return
					}
					if scenario != "unpersisted" {
						mission.Stops[0].HandoverStatus = "VERIFIED"
						mission.Version++
					}
				} else {
					reads++
					if r.URL.Path != expected {
						t.Error("incorrect native read path")
					}
				}
				_ = json.NewEncoder(w).Encode(map[string]any{"success": true, "data": mission})
			}))
			defer server.Close()
			authority := &Dispatch{Origin: server.URL, Secret: []byte("test-secret"), Enabled: true}
			observation, err := authority.Read(context.Background(), b, "PICKUP", "correlation")
			if err != nil || observation.Status != "ACTIVE" {
				t.Fatalf("read failed %v", err)
			}
			switch scenario {
			case "foreign_stop":
				b.StopRef = "other"
			case "foreign_manifest":
				b.ManifestVersion++
			case "foreign_mission":
				mission.MissionRef = "dcm_other"
			}
			c := Confirmation{Binding: b, HandoverRef: observation.HandoverRef, Method: "OTP", Credential: "test-otp", OperationRef: "operation", CorrelationID: "correlation"}
			observed, err := (Router{"DISPATCH": authority}).ConfirmPickup(context.Background(), c)
			if scenario == "valid" {
				if err != nil || observed.Status != "CONSUMED" || posts != 1 || reads != 3 {
					t.Fatalf("verification failed %v posts=%d reads=%d", err, posts, reads)
				}
			} else {
				if err == nil {
					t.Fatal("unproven pickup was accepted")
				}
				if scenario == "wrong_code" && !errors.Is(err, ErrRejected) {
					t.Fatal(err)
				}
				if (scenario == "foreign_stop" || scenario == "foreign_manifest" || scenario == "foreign_mission") && posts != 0 {
					t.Fatal("foreign scope mutated")
				}
			}
		})
	}
}
