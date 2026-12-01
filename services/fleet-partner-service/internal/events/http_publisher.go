package events

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"
)

// HTTPPublisher delivers a stored envelope to one service's event route,
// signed with the platform service-auth contract. Redelivery sends the same
// event id and bytes, so the receiver's inbox applies it once. Pair it with
// an OutboxWorker whose Route limits it to that service's event types.
type HTTPPublisher struct {
	url, serviceName string
	secret           []byte
	client           *http.Client
}

// NewHTTPPublisher builds a publisher for baseURL+path, signing as
// serviceName.
func NewHTTPPublisher(baseURL, path, serviceName string, secret []byte, timeout time.Duration) (*HTTPPublisher, error) {
	baseURL = strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if baseURL == "" || path == "" || serviceName == "" || len(secret) == 0 {
		return nil, errors.New("events: http publisher needs a URL, path, service name and secret")
	}
	if timeout <= 0 {
		timeout = 10 * time.Second
	}
	return &HTTPPublisher{url: baseURL + path, serviceName: serviceName, secret: secret, client: &http.Client{Timeout: timeout}}, nil
}

// Publish posts one record. 2xx settles it; 409 (an event id already used
// for a different event) is settled too, as retrying can never succeed.
func (p *HTTPPublisher) Publish(ctx context.Context, record OutboxRecord) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, p.url, bytes.NewReader(record.Payload))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", record.ID)
	if err = serviceauth.SignRequest(req, p.serviceName, p.secret, record.Payload, time.Now().UTC()); err != nil {
		return err
	}
	resp, err := p.client.Do(req)
	if err != nil {
		return fmt.Errorf("events: delivery outcome unknown: %w", err)
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 8<<10))
	if resp.StatusCode == http.StatusConflict || (resp.StatusCode >= 200 && resp.StatusCode < 300) {
		return nil
	}
	return fmt.Errorf("events: consumer returned http_%d", resp.StatusCode)
}
