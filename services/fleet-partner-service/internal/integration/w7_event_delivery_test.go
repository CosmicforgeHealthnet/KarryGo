package integration_test

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/serviceauth"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

type w7Receiver struct {
	mu       sync.Mutex
	received []events.WireEnvelope
	status   func(events.WireEnvelope) int
	server   *httptest.Server
}

func newW7Receiver(t *testing.T, secret string) *w7Receiver {
	r := &w7Receiver{status: func(events.WireEnvelope) int { return http.StatusAccepted }}
	verifier := serviceauth.NewVerifier(serviceauth.Secrets{"fleet-partner-service": []byte(secret)}, time.Minute)
	r.server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.URL.Path != events.ConsumerEventPath || req.Method != http.MethodPost {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		caller, err := verifier.VerifyRequest(req)
		if err != nil || caller != "fleet-partner-service" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		body, _ := io.ReadAll(req.Body)
		var wire events.WireEnvelope
		if err := json.Unmarshal(body, &wire); err != nil || wire.EventID != req.Header.Get("X-Fleet-Event-Id") {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		r.mu.Lock()
		r.received = append(r.received, wire)
		r.mu.Unlock()
		w.WriteHeader(r.status(wire))
	}))
	t.Cleanup(r.server.Close)
	return r
}

func (r *w7Receiver) events() []events.WireEnvelope {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]events.WireEnvelope(nil), r.received...)
}

func TestW7SignedDeliveryOrderingDeadLetterReplayAndPause(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W7 Delivery Co", "RC-W7-DELIVERY")
	good := newW7Receiver(t, "good-secret")
	slow := newW7Receiver(t, "slow-secret")
	slow.status = func(events.WireEnvelope) int { return http.StatusServiceUnavailable }

	subs := []events.Subscription{
		{Name: "good-consumer", BaseURL: good.server.URL, Patterns: []string{"transport_order.*"}, Secret: []byte("good-secret")},
		{Name: "slow-consumer", BaseURL: slow.server.URL, Patterns: []string{"*"}, Secret: []byte("slow-secret")},
	}
	repo := events.NewDeliveryRepository(pool)
	if err := repo.SyncConsumers(ctx, subs); err != nil {
		t.Fatal(err)
	}
	outbox := events.NewOutboxRepository(pool)
	for version := int64(1); version <= 3; version++ {
		env, err := events.NewEnvelope("organization.orders.order.updated.v1", 1, "order", "ord_w7", version, org.ID, "cor_w7", map[string]any{"v": version}, false)
		if err != nil {
			t.Fatal(err)
		}
		if err := outbox.Append(ctx, pool, env); err != nil {
			t.Fatal(err)
		}
	}
	other, _ := events.NewEnvelope("asset.created.v1", 1, "asset", "ast_w7", 1, org.ID, "cor_w7", map[string]any{}, false)
	if err := outbox.Append(ctx, pool, other); err != nil {
		t.Fatal(err)
	}
	var goodRows, slowRows int
	_ = pool.QueryRow(ctx, `SELECT count(*) FILTER (WHERE consumer='good-consumer'), count(*) FILTER (WHERE consumer='slow-consumer') FROM fleet_partner_event_deliveries`).Scan(&goodRows, &slowRows)
	if goodRows != 3 || slowRows != 4 {
		t.Fatalf("fan-out rows good=%d slow=%d, want 3 and 4 (allowlist)", goodRows, slowRows)
	}

	clients := map[string]events.Subscription{}
	for _, s := range subs {
		clients[s.Name] = s
	}
	worker := &events.DeliveryWorker{Repository: repo, Deliverer: &events.HTTPDeliverer{Consumers: clients, Timeout: 2 * time.Second},
		Metrics: observability.NewMetrics(), Owner: "w7-test", Lease: time.Minute, BatchSize: 1, MaxAttempts: 2}
	for i := 0; i < 5; i++ {
		worker.Tick(ctx)
	}
	got := good.events()
	if len(got) != 3 {
		t.Fatalf("good consumer got %d events, want 3 despite the failing consumer", len(got))
	}
	for i, wire := range got {
		if wire.Aggregate.Version != int64(i+1) || wire.EventType != "transport_order.updated" || wire.Producer != "fleet-partner-service" {
			t.Fatalf("event %d out of order or misnamed: %+v", i, wire)
		}
	}
	// The failing consumer retried, then dead-lettered only its own rows.
	_, _ = pool.Exec(ctx, `UPDATE fleet_partner_event_deliveries SET available_at=now() WHERE consumer='slow-consumer'`)
	for i := 0; i < 6; i++ {
		worker.Tick(ctx)
		_, _ = pool.Exec(ctx, `UPDATE fleet_partner_event_deliveries SET available_at=now() WHERE consumer='slow-consumer' AND status='PENDING'`)
	}
	dead, err := repo.ListDeadLettered(ctx, "slow-consumer", 50)
	if err != nil || len(dead) != 4 {
		t.Fatalf("slow-consumer dead letters = %d (%v), want 4", len(dead), err)
	}

	// Permanent rejection dead-letters on the first attempt.
	slow.status = func(events.WireEnvelope) int { return http.StatusAccepted }
	action := events.OperatorAction{OperatorService: "admin-backoffice-service", ActorReference: "op_1", Reason: "consumer fixed"}
	if err := repo.SetConsumerPaused(ctx, "slow-consumer", true, action); err != nil {
		t.Fatal(err)
	}
	queued, err := repo.ReplayRange(ctx, events.RangeReplay{Consumer: "slow-consumer", From: time.Now().Add(-time.Hour), To: time.Now().Add(time.Minute),
		EventTypes: []string{"organization.orders.order.*"}}, action)
	if err != nil || queued != 3 {
		t.Fatalf("replay range queued=%d err=%v, want 3", queued, err)
	}
	before := len(slow.events())
	worker.Tick(ctx)
	if len(slow.events()) != before {
		t.Fatal("a paused consumer must receive nothing")
	}
	if err := repo.SetConsumerPaused(ctx, "slow-consumer", false, action); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 4; i++ {
		worker.Tick(ctx)
	}
	replayed := slow.events()[before:]
	if len(replayed) != 3 {
		t.Fatalf("replayed deliveries = %d, want 3", len(replayed))
	}
	for _, wire := range replayed {
		if !wire.Metadata.Backfill {
			t.Fatalf("replayed delivery must carry metadata.backfill=true: %+v", wire)
		}
	}
	var audits int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_platform_operator_audit WHERE target_id='slow-consumer'`).Scan(&audits)
	if audits != 3 {
		t.Fatalf("operator audit rows = %d, want 3 (pause, replay, resume)", audits)
	}
	if _, err := pool.Exec(ctx, `DELETE FROM fleet_partner_platform_operator_audit`); err == nil {
		t.Fatal("operator audit must be append-only")
	}
	if err := repo.SetConsumerPaused(ctx, "slow-consumer", true, events.OperatorAction{OperatorService: "x", Reason: ""}); err == nil {
		t.Fatal("a reason is required")
	}
}

// TestW7OutboxClaimKeepsAggregateOrder proves Section 61 ordering on the
// outbox path: a later event of an aggregate is not claimed while an earlier
// one is still pending, and becomes claimable once it is published.
func TestW7OutboxClaimKeepsAggregateOrder(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W7 Order Co", "RC-W7-ORDER")
	repo := events.NewOutboxRepository(pool)
	var ids []string
	for v := int64(1); v <= 2; v++ {
		env, _ := events.NewEnvelope("organization.orders.order.updated.v1", 1, "order", "ord_order", v, org.ID, "c", map[string]any{}, false)
		if err := repo.Append(ctx, pool, env); err != nil {
			t.Fatal(err)
		}
		ids = append(ids, env.EventID)
	}
	first, err := repo.ClaimBatch(ctx, "o1", time.Minute, 10)
	if err != nil || len(first) != 1 || first[0].ID != ids[0] {
		t.Fatalf("first claim = %+v %v, want only the oldest event", first, err)
	}
	if err := repo.MarkPublished(ctx, "o1", ids[0]); err != nil {
		t.Fatal(err)
	}
	second, err := repo.ClaimBatch(ctx, "o2", time.Minute, 10)
	if err != nil || len(second) != 1 || second[0].ID != ids[1] {
		t.Fatalf("second claim = %+v %v, want the next event", second, err)
	}
}
