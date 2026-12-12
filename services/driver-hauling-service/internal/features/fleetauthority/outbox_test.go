package fleetauthority

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

func TestFleetDeliveryKeepsEventIdentityWithFreshTransportNonce(t *testing.T) {
	type observed struct {
		id, nonce string
	}
	requests := make(chan observed, 2)
	fleet := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var event struct {
			ID string `json:"eventId"`
		}
		if err := json.NewDecoder(r.Body).Decode(&event); err != nil {
			t.Error(err)
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		requests <- observed{id: event.ID, nonce: r.Header.Get(serviceauth.HeaderNonce)}
		w.WriteHeader(http.StatusOK)
	}))
	defer fleet.Close()

	worker := OutboxWorker{URL: fleet.URL, Secret: []byte("fixture-key"), Client: fleet.Client()}
	event := outboxRow{ID: "original-event", AggregateType: "REQUEST", Occurred: time.Now(), Payload: []byte("{}")}
	for range 2 {
		if err := worker.deliver(context.Background(), event); err != nil {
			t.Fatal(err)
		}
	}
	first, second := <-requests, <-requests
	if first.id != event.ID || second.id != event.ID || first.nonce == "" || second.nonce == "" || first.nonce == second.nonce {
		t.Fatal("delivery did not preserve event identity while renewing the signed transport nonce")
	}
}
