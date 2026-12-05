package outbox

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/outbox"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// TargetCommunication is the outbox target for customer-driver chat events
// (written by the taxi_bookings chat triggers, migration 032).
const TargetCommunication = "communication-service"

// CommunicationEventsPath is communication-service's event route.
const CommunicationEventsPath = "/internal/communication/v1/events"

// CommunicationDestination delivers one chat row to communication-service as
// a platform event envelope, signed with the service HMAC. The row's payload
// is {"version": n, "body": <commcontract event>}.
type CommunicationDestination struct {
	BaseURL     string
	ServiceName string
	Secret      []byte
	HTTPClient  *http.Client
}

// Deliver posts one row. 2xx and 409 (an event id already used for another
// event, which no retry can fix) settle it; 400 is a permanent refusal of the
// event itself and dead-letters at once; anything else is retried.
func (d CommunicationDestination) Deliver(ctx context.Context, record Record) error {
	if strings.TrimSpace(d.BaseURL) == "" || len(d.Secret) == 0 {
		return errors.New("chat event delivery is not configured")
	}
	var row struct {
		Version int64           `json:"version"`
		Body    json.RawMessage `json:"body"`
	}
	if err := json.Unmarshal(record.Payload, &row); err != nil || row.Version < 1 || len(row.Body) == 0 {
		return &TerminalDeliveryError{Code: "chat_payload_invalid", Err: err}
	}
	var ref struct {
		SourceRef string `json:"sourceRef"`
	}
	_ = json.Unmarshal(row.Body, &ref)
	envelope := outbox.Envelope{
		EventID: record.ID, EventType: record.EventType, SchemaVersion: 1,
		AggregateType: "TaxiRideChat", AggregateID: ref.SourceRef, AggregateVersion: row.Version,
		OccurredAt: record.OccurredAt.UTC(), Producer: d.ServiceName, Payload: row.Body,
	}
	raw, err := json.Marshal(envelope)
	if err != nil {
		return &TerminalDeliveryError{Code: "chat_envelope_encode_failed", Err: err}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, strings.TrimRight(d.BaseURL, "/")+CommunicationEventsPath, bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", record.IdempotencyKey)
	if err = serviceauth.SignRequest(req, d.ServiceName, d.Secret, raw, time.Now().UTC()); err != nil {
		return err
	}
	client := d.HTTPClient
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("chat event delivery outcome unknown: %w", err)
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 8<<10))
	switch {
	case resp.StatusCode >= 200 && resp.StatusCode < 300, resp.StatusCode == http.StatusConflict:
		return nil
	case resp.StatusCode == http.StatusBadRequest:
		return &TerminalDeliveryError{Code: "chat_event_refused"}
	}
	return fmt.Errorf("communication-service returned http_%d", resp.StatusCode)
}
