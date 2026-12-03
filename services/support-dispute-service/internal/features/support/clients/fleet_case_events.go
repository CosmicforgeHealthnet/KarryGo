package supportclients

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

// FleetSupportEventsPath is Fleet's internal support-event ingest route.
const FleetSupportEventsPath = "/internal/fleet-partner/v1/support/events"

// FleetCaseEventPublisher delivers support.case.changed rows from
// support_fleet_case_outbox to fleet-partner-service (W8, gap 60-2).
//
// Fleet's route binds the stored payload as its body and takes the
// organization from the X-Organization-ID header, so the header is read back
// from the payload rather than trusted from anywhere else. Redelivery reuses
// the same eventId; Fleet's support inbox deduplicates on it.
type FleetCaseEventPublisher struct {
	url    string
	secret []byte
	client *http.Client
}

// NewFleetCaseEventPublisher builds the publisher for a bare-origin Fleet URL.
func NewFleetCaseEventPublisher(baseURL string, secret []byte, timeout time.Duration) (*FleetCaseEventPublisher, error) {
	if strings.TrimSpace(baseURL) == "" || len(secret) == 0 {
		return nil, errors.New("fleet case events: Fleet URL and secret are required")
	}
	if timeout <= 0 {
		timeout = 10 * time.Second
	}
	return &FleetCaseEventPublisher{url: strings.TrimRight(baseURL, "/") + FleetSupportEventsPath,
		secret: secret, client: &http.Client{Timeout: timeout}}, nil
}

// Publish delivers one outbox record.
func (p *FleetCaseEventPublisher) Publish(ctx context.Context, record outbox.Record) error {
	var head struct {
		OrganizationID string `json:"organizationId"`
	}
	if err := json.Unmarshal(record.Payload, &head); err != nil || strings.TrimSpace(head.OrganizationID) == "" {
		return fmt.Errorf("fleet case events: record %s has no organization", record.ID)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, p.url, bytes.NewReader(record.Payload))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Organization-ID", head.OrganizationID)
	req.Header.Set("Idempotency-Key", record.ID)
	req.Header.Set("X-Event-ID", record.ID)
	if err = serviceauth.SignRequest(req, "support-dispute-service", p.secret, record.Payload, time.Now().UTC()); err != nil {
		return err
	}
	resp, err := p.client.Do(req)
	if err != nil {
		return fmt.Errorf("fleet case events: delivery outcome unknown: %w", err)
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 8<<10))
	if resp.StatusCode == http.StatusConflict || (resp.StatusCode >= 200 && resp.StatusCode < 300) {
		return nil
	}
	return fmt.Errorf("fleet case events: Fleet returned http_%d", resp.StatusCode)
}
