package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
	"cosmicforge/logistics/shared/go/walletclient"
)

func TestCommerceHoldRefusalPreservesIntentAndClassifiesOnlyInsufficientFunds(t *testing.T) {
	for _, tc := range []struct {
		name, code   string
		status       int
		insufficient bool
	}{
		{"insufficient balance", "insufficient_funds", 409, true},
		{"idempotency conflict", "conflict", 409, false},
		{"authority outage", "service_unavailable", 503, false},
		{"unexpected status", "insufficient_funds", 500, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			creates, holds := 0, 0
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				if strings.HasSuffix(r.URL.Path, "/hold") {
					holds++
					var body map[string]string
					if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
						t.Error(err)
					}
					if body["idempotency_key"] != "parent-order-payment-order:hold" {
						t.Errorf("hold key changed: %q", body["idempotency_key"])
					}
					w.WriteHeader(tc.status)
					_ = json.NewEncoder(w).Encode(map[string]any{"success": false, "error": map[string]any{"code": tc.code, "message": "refused"}})
					return
				}
				creates++
				_ = json.NewEncoder(w).Encode(map[string]any{"success": true, "data": map[string]any{"payment_intent_id": "intent-existing", "payment_reference": "payment-existing", "status": "CREATED"}})
			}))
			defer server.Close()
			authority := newSection17FPaymentAuthority(true, server.URL, "test-secret", time.Second)
			result, err := authority.AuthorizeCommercePayment(context.Background(), orders.CommercePaymentRequest{ParentOrderID: "order", IdempotencyKey: "parent-order-payment-order"})
			if errors.Is(err, orders.ErrInsufficientFunds) != tc.insufficient {
				t.Fatalf("wrong refusal classification: %v", err)
			}
			if err == nil {
				t.Fatal("refusal reported as success")
			}
			if !tc.insufficient {
				var upstream *walletclient.RequestError
				if !errors.As(err, &upstream) {
					t.Fatalf("lost upstream error: %v", err)
				}
			}
			if result.IntentID != "intent-existing" || result.Reference != "payment-existing" || result.Status != "CREATED" {
				t.Fatalf("lost existing intent: %+v", result)
			}
			if creates != 1 || holds != 1 {
				t.Fatalf("unexpected retry: creates=%d holds=%d", creates, holds)
			}
		})
	}
}
