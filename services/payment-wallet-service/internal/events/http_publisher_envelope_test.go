package events

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// The same event and payload is an acknowledged duplicate, whereas a
// payload conflict leaves the outbox record unresolved for investigation.
func TestPublishClassifiesFleetEnvelopeAndLegacyBodies(t *testing.T) {
	for _, tc := range []struct {
		name    string
		status  int
		body    string
		wantErr bool
	}{
		{"recorded envelope applied", http.StatusOK, `{"data":{"status":"ACCEPTED"},"meta":{"requestId":"r"}}`, false},
		{"legacy bare applied", http.StatusOK, `{"status":"ACCEPTED"}`, false},
		{"duplicate accepted", http.StatusOK, `{"data":{"status":"DUPLICATE"}}`, false},
		{"recorded envelope conflict", http.StatusConflict,
			`{"error":{"code":"payload_hash_mismatch","message":"x","retryable":false,"details":[],"requestId":"r"}}`, true},
		{"recorded envelope invalid", http.StatusUnprocessableEntity,
			`{"error":{"code":"invalid_envelope","message":"x","retryable":false,"details":[],"requestId":"r"}}`, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer server.Close()
			publisher, err := NewHTTPPublisher(server.URL, "", "payment-wallet-service", []byte("secret"), time.Second)
			if err != nil {
				t.Fatalf("NewHTTPPublisher: %v", err)
			}
			err = publisher.Publish(context.Background(), OutboxRecord{ID: "evt_1", Payload: []byte(`{}`)})
			if (err != nil) != tc.wantErr {
				t.Fatalf("Publish error = %v, wantErr %v", err, tc.wantErr)
			}
			if errors.Is(err, errConsumerConflict) != (tc.status == http.StatusConflict) {
				t.Fatalf("incorrect conflict classification: %v", err)
			}
		})
	}
}

func TestPublishRefusesRedirectWithoutForwardingTheEvent(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/other" {
			t.Error("finance event followed a redirect")
			w.WriteHeader(http.StatusOK)
			return
		}
		http.Redirect(w, r, "/other", http.StatusTemporaryRedirect)
	}))
	defer server.Close()
	publisher, err := NewHTTPPublisher(server.URL, "", "payment-wallet-service", []byte("secret"), time.Second)
	if err != nil {
		t.Fatal(err)
	}
	if err := publisher.Publish(context.Background(), OutboxRecord{ID: "event", Payload: []byte("{}")}); err == nil {
		t.Fatal("redirect counted as delivery")
	}
}
