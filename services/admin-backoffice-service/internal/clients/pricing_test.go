package clients

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

func TestPricingDraftDamagedSuccessIsUncertain(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("{"))
	}))
	defer server.Close()
	client, err := NewPricing(server.URL, []byte(strings.Repeat("p", 32)))
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	op := PricingOperation{Method: http.MethodPut, Path: "policy.version", Target: "version-1",
		Staff: "staff-1", Reason: "CASE-1", IdempotencyKey: "command-1", Payload: json.RawMessage(`{}`)}
	if _, err := client.Execute(context.Background(), op); err != ErrUnavailable {
		t.Fatalf("malformed success response: got %v, want uncertain transport outcome", err)
	}
	if _, err := client.Execute(context.Background(), PricingOperation{Method: http.MethodGet, Path: "policy.version", Target: "version-1"}); err != ErrInvalid {
		t.Fatalf("malformed read response: got %v, want invalid response", err)
	}
}

func TestPricingAdminClientUsesFixedSignedRoutesAndResolveQuery(t *testing.T) {
	secret := []byte(strings.Repeat("p", 32))
	var seen int
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seen++
		if _, err := serviceauth.NewVerifier(serviceauth.Secrets{"admin-backoffice-service": secret}, time.Minute).VerifyRequest(r); err != nil {
			t.Error(err)
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if seen == 1 {
			if r.Method != http.MethodPost || r.URL.Path != "/internal/pricing/v1/admin/policy-versions/version-1/approve" || r.Header.Get("X-Idempotency-Key") != "command-1" {
				t.Fatalf("unexpected command transport: %s %s", r.Method, r.URL.String())
			}
		} else if r.Method != http.MethodGet || r.URL.Path != "/internal/pricing/v1/admin/resolve" || r.URL.Query().Get("kind") != "taxi_fare" || r.URL.Query().Get("zone_id") != "zone-1" {
			t.Fatalf("resolve was not translated to the owner GET contract: %s %s", r.Method, r.URL.String())
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]any{"ok": true})
	}))
	defer server.Close()
	client, err := NewPricing(server.URL, secret)
	if err != nil {
		t.Fatal(err)
	}
	client.client = server.Client()
	defer client.Close()
	if _, err = client.Execute(context.Background(), PricingOperation{Method: http.MethodPost, Path: "policy.approve", Target: "version-1", Staff: "staff-1", Reason: "CASE-1", IdempotencyKey: "command-1", Payload: json.RawMessage(`{"performed_by":"staff-1","reason":"CASE-1","expected_body_hash":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}`)}); err != nil {
		t.Fatal(err)
	}
	if _, err = client.Execute(context.Background(), PricingOperation{Method: http.MethodPost, Path: "resolve", Staff: "staff-1", Reason: "CASE-1", IdempotencyKey: "command-2", Payload: json.RawMessage(`{"kind":"taxi_fare","zone_id":"zone-1"}`)}); err != nil {
		t.Fatal(err)
	}
	if _, err = client.Execute(context.Background(), PricingOperation{Method: http.MethodPost, Path: "policy.approve", Target: "../secret", Staff: "staff-1", Reason: "CASE-1", IdempotencyKey: "command-3", Payload: json.RawMessage(`{}`)}); err == nil {
		t.Fatal("unsafe target accepted")
	}
	if seen != 2 {
		t.Fatalf("unexpected request count %d", seen)
	}
}

func TestPricingAdminClientGeographyAndQuoteRoutesAreFixed(t *testing.T) {
	for _, c := range []struct {
		op   PricingOperation
		path string
		ok   bool
	}{
		{PricingOperation{Method: http.MethodGet, Path: "geography/countries"}, "geography/countries", true},
		{PricingOperation{Method: http.MethodGet, Path: "geography/markets"}, "geography/markets", true},
		{PricingOperation{Method: http.MethodGet, Path: "geography.market.zones", Target: "mkt_1"}, "geography/markets/mkt_1/zones", true},
		{PricingOperation{Method: http.MethodGet, Path: "geography.zone.versions", Target: "zn_1"}, "geography/zones/zn_1/versions", true},
		{PricingOperation{Method: http.MethodGet, Path: "geography.zone.mappings", Target: "zn_1"}, "geography/zones/zn_1/mappings", true},
		{PricingOperation{Method: http.MethodPost, Path: "geography/changes"}, "geography/changes", true},
		{PricingOperation{Method: http.MethodPost, Path: "geography.change.activate", Target: "gch_1"}, "geography/changes/gch_1/activate", true},
		{PricingOperation{Method: http.MethodGet, Path: "quotes"}, "quotes", true},
		{PricingOperation{Method: http.MethodGet, Path: "quote", Target: "pq_1"}, "quotes/pq_1", true},
		{PricingOperation{Method: http.MethodGet, Path: "shadow/summary"}, "shadow/summary", true},
		{PricingOperation{Method: http.MethodPost, Path: "quotes"}, "", false},
		{PricingOperation{Method: http.MethodPost, Path: "geography/countries"}, "", false},
		{PricingOperation{Method: http.MethodGet, Path: "geography.change.activate", Target: "gch_1"}, "", false},
		{PricingOperation{Method: http.MethodGet, Path: "quote", Target: "../x"}, "", false},
	} {
		path, ok := pricingRoute(c.op)
		if ok != c.ok || ok && path != c.path {
			t.Errorf("%+v -> %q %v, want %q %v", c.op, path, ok, c.path, c.ok)
		}
	}
}
