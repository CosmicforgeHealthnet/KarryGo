package events

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"sync"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tracing"
)

// HTTPDeliverer posts one Section 61 envelope to a consumer service, signed
// with shared/go/serviceauth as caller "fleet-partner-service". The exact
// contract is docs/implementation/fleet-sections-34-72/EVENT-CONSUMER-CONTRACT.md.
type HTTPDeliverer struct {
	Client  *http.Client
	Timeout time.Duration
	// Consumers maps consumer name to its subscription (URL + secret).
	Consumers map[string]Subscription
	Now       func() time.Time
}

// DeliveryResult classifies one HTTP attempt.
type DeliveryResult struct {
	StatusCode int
	Accepted   bool
	Permanent  bool
	Err        error
}

// Deliver performs one signed POST.
func (h *HTTPDeliverer) Deliver(ctx context.Context, d Delivery) DeliveryResult {
	sub, ok := h.Consumers[d.Consumer]
	if !ok || len(sub.Secret) == 0 {
		return DeliveryResult{Err: fmt.Errorf("events: consumer %s is not configured with a secret", d.Consumer)}
	}
	var stored Envelope
	if err := json.Unmarshal(d.StoredEnvelope, &stored); err != nil {
		return DeliveryResult{Permanent: true, Err: fmt.Errorf("events: stored envelope unreadable: %w", err)}
	}
	wire := stored.Wire()
	if d.Backfill {
		wire.Metadata.Backfill = true
	}
	body, err := json.Marshal(wire)
	if err != nil {
		return DeliveryResult{Permanent: true, Err: fmt.Errorf("events: encode envelope: %w", err)}
	}
	timeout := h.Timeout
	if timeout <= 0 {
		timeout = 4 * time.Second
	}
	callCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	req, err := http.NewRequestWithContext(callCtx, http.MethodPost, sub.BaseURL+ConsumerEventPath, bytes.NewReader(body))
	if err != nil {
		return DeliveryResult{Permanent: true, Err: err}
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Fleet-Event-Id", wire.EventID)
	req.Header.Set("X-Fleet-Event-Type", wire.EventType)
	req.Header.Set("X-Fleet-Delivery-Attempt", strconv.Itoa(d.Attempts+1))
	if wire.Traceparent != "" {
		req.Header.Set("traceparent", wire.Traceparent)
	}
	now := time.Now()
	if h.Now != nil {
		now = h.Now()
	}
	if err := serviceauth.SignRequest(req, config.ServiceName, sub.Secret, body, now); err != nil {
		return DeliveryResult{Err: err}
	}
	client := h.Client
	if client == nil {
		client = &http.Client{Timeout: timeout}
	}
	resp, err := client.Do(req)
	if err != nil {
		return DeliveryResult{Err: fmt.Errorf("events: delivery to %s did not complete", d.Consumer)}
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64*1024))
	return ClassifyDeliveryStatus(resp.StatusCode)
}

// ClassifyDeliveryStatus maps a consumer response onto accept / retry /
// permanent rejection exactly as the consumer contract states.
func ClassifyDeliveryStatus(status int) DeliveryResult {
	switch {
	case status >= 200 && status < 300:
		return DeliveryResult{StatusCode: status, Accepted: true}
	case status == http.StatusRequestTimeout || status == http.StatusTooEarly || status == http.StatusTooManyRequests:
		return DeliveryResult{StatusCode: status, Err: fmt.Errorf("consumer returned %d", status)}
	case status >= 400 && status < 500:
		return DeliveryResult{StatusCode: status, Permanent: true, Err: fmt.Errorf("consumer rejected the event with %d", status)}
	default:
		return DeliveryResult{StatusCode: status, Err: fmt.Errorf("consumer returned %d", status)}
	}
}

// Deliverer is the transport port of the delivery worker.
type Deliverer interface {
	Deliver(ctx context.Context, d Delivery) DeliveryResult
}

// DeliveryWorker drains every consumer's deliveries. Consumers are served
// concurrently each tick, so one slow or failing consumer never delays the
// others; within a consumer, deliveries are claimed in aggregate order.
type DeliveryWorker struct {
	Repository   *DeliveryRepository
	Deliverer    Deliverer
	Metrics      *observability.Metrics
	Owner        string
	PollInterval time.Duration
	Lease        time.Duration
	BatchSize    int
	MaxAttempts  int
	Environment  string
}

// Run polls until ctx is cancelled.
func (w *DeliveryWorker) Run(ctx context.Context) {
	interval := w.PollInterval
	if interval <= 0 {
		interval = 2 * time.Second
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			w.Tick(ctx)
		}
	}
}

// Tick runs one delivery pass (exported for tests).
func (w *DeliveryWorker) Tick(ctx context.Context) {
	if recovered, err := w.Repository.RecoverExpiredLeases(ctx); err == nil && recovered > 0 {
		w.Metrics.IncCounter("fleet_partner_event_delivery_leases_recovered_total", nil, float64(recovered))
	}
	consumers, err := w.Repository.ActiveConsumers(ctx)
	if err != nil {
		w.Metrics.IncCounter("fleet_partner_event_delivery_claim_errors_total", nil, 1)
		return
	}
	var wg sync.WaitGroup
	for _, consumer := range consumers {
		wg.Add(1)
		go func(consumer string) {
			defer wg.Done()
			w.drainConsumer(ctx, consumer)
		}(consumer)
	}
	wg.Wait()
}

func (w *DeliveryWorker) drainConsumer(ctx context.Context, consumer string) {
	lease := w.Lease
	if lease <= 0 {
		lease = time.Minute
	}
	claimed, err := w.Repository.ClaimForConsumer(ctx, consumer, w.Owner, lease, w.BatchSize, w.MaxAttempts)
	if err != nil {
		w.Metrics.IncCounter("fleet_partner_event_delivery_claim_errors_total", map[string]string{"consumer": consumer}, 1)
		return
	}
	for _, d := range claimed {
		w.deliverOne(ctx, d)
	}
}

func (w *DeliveryWorker) deliverOne(ctx context.Context, d Delivery) {
	labels := map[string]string{"consumer": d.Consumer}
	spanCtx, endSpan := tracing.StartSpan(ctx, w.Metrics, config.ServiceName, w.Environment, "event.deliver",
		map[string]any{"eventId": d.EventID, "eventType": d.EventType, "consumer": d.Consumer})
	result := w.Deliverer.Deliver(spanCtx, d)
	logFields := map[string]any{"eventId": d.EventID, "eventType": d.EventType, "consumer": d.Consumer,
		"attempt": d.Attempts + 1, "statusCode": result.StatusCode}
	if result.Accepted {
		w.Metrics.IncCounter("fleet_partner_event_deliveries_total", labels, 1)
		_ = w.Repository.MarkDelivered(ctx, w.Owner, d, result.StatusCode)
		observability.Log(config.ServiceName, w.Environment, "info", "event_delivered", logFields)
		endSpan(nil)
		return
	}
	w.Metrics.IncCounter("fleet_partner_event_delivery_failures_total", labels, 1)
	if result.Permanent {
		logFields["safeErrorClass"] = "permanent_rejection"
	} else {
		logFields["safeErrorClass"] = "retryable"
	}
	observability.Log(config.ServiceName, w.Environment, "warn", "event_delivery_failed", logFields)
	_ = w.Repository.MarkFailed(ctx, w.Owner, d, result.StatusCode, result.Err, result.Permanent, w.MaxAttempts)
	endSpan(result.Err)
}

// FanoutPublisher is the outbox Publisher used when signed HTTP delivery is
// the only transport: each consumer's deliveries were already created in the
// appending transaction, so the outbox record is complete once committed.
type FanoutPublisher struct{}

// Publish always succeeds.
func (FanoutPublisher) Publish(context.Context, OutboxRecord) error { return nil }

// RoutingDeliverer hands each consumer's deliveries to the deliverer
// registered for it, and every other consumer's to Default. It lets an
// in-process consumer (X4: "notification-realtime", which publishes to a
// notification-service realtime audience instead of posting the envelope)
// share the worker's ordering, retry, dead-letter and replay.
type RoutingDeliverer struct {
	Default Deliverer
	Routes  map[string]Deliverer
}

// Deliver routes one delivery.
func (r RoutingDeliverer) Deliver(ctx context.Context, d Delivery) DeliveryResult {
	if deliverer, ok := r.Routes[d.Consumer]; ok && deliverer != nil {
		return deliverer.Deliver(ctx, d)
	}
	return r.Default.Deliver(ctx, d)
}
