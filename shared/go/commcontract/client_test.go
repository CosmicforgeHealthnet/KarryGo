package commcontract

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

func server(t *testing.T, status int, body string) (*httptest.Server, *[]string) {
	t.Helper()
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{"vendor-service": []byte("secret-0123456789abcdef0123456789")}, time.Minute)
	var seen []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		caller, err := verifier.VerifyRequest(r)
		if err != nil || caller != "vendor-service" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		seen = append(seen, r.Method+" "+r.URL.RequestURI())
		w.WriteHeader(status)
		_, _ = w.Write([]byte(body))
	}))
	t.Cleanup(srv.Close)
	return srv, &seen
}

func client(url string) Client {
	return Client{BaseURL: url, ServiceName: "vendor-service", Secret: []byte("secret-0123456789abcdef0123456789")}
}

func TestClientSignsAndDecodes(t *testing.T) {
	srv, seen := server(t, http.StatusCreated, `{"success":true,"data":{"userToken":"cfut_sbx_x","userId":"u1","expiresAt":"2026-12-01T00:00:00Z"}}`)
	s, err := client(srv.URL).IssueSession(context.Background(), SessionRequest{ActorType: ActorVendorBranch, ActorID: "br_1", DisplayName: "Shop"})
	if err != nil || s.UserToken != "cfut_sbx_x" || s.UserID != "u1" {
		t.Fatalf("session: %+v %v", s, err)
	}
	if _, err := client(srv.URL).Threads(context.Background(), ActorVendorBranch, "br_1"); err != nil {
		t.Fatalf("threads (signed GET with a query): %v", err)
	}
	if len(*seen) != 2 || (*seen)[1] != "GET /internal/communication/v1/threads?actorId=br_1&actorType=vendor_branch" {
		t.Fatalf("requests: %v", *seen)
	}
}

func TestClientErrorsAreSafeToShow(t *testing.T) {
	srv, _ := server(t, http.StatusConflict, `{"success":false,"error":{"code":"CONFLICT","message":"This chat has ended. Contact support if you need help."}}`)
	_, err := client(srv.URL).PlaceCall(context.Background(), "t1", CallRequest{ActorType: ActorVendorBranch, ActorID: "br_1", EndpointID: "e", RequestKey: "k"})
	var e *Error
	if !errors.As(err, &e) || e.Status != 409 || e.Message != "This chat has ended. Contact support if you need help." {
		t.Fatalf("conflict: %v", err)
	}
	srv5, _ := server(t, http.StatusInternalServerError, `{"success":false,"error":{"code":"INTERNAL","message":"pq: connection refused to 10.0.0.5"}}`)
	_, err = client(srv5.URL).IssueSession(context.Background(), SessionRequest{})
	if !errors.As(err, &e) || e.Message != "Chat is unavailable right now. Please try again." {
		t.Fatalf("a server error leaked its internal message: %v", err)
	}
}

func TestUnconfiguredClient(t *testing.T) {
	if _, err := (Client{}).IssueSession(context.Background(), SessionRequest{}); !errors.Is(err, ErrNotConfigured) {
		t.Fatal(err)
	}
}
