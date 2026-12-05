package providers

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/serviceauth"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

// Endpoint is one source service's decision ingress.
type Endpoint struct {
	BaseURL string
	Secret  []byte
}

// CallbackWorker durably delivers decisions to the source service that owns
// the subject. The decision is already committed here; delivery only brings
// the source into step, so it is retried with backoff and dead-lettered for
// an operator rather than dropped.
type CallbackWorker struct {
	db        *pgxpool.Pool
	endpoints map[string]Endpoint
	client    *http.Client
}

// NewCallbackWorker keeps only reachable endpoints, keyed by source service.
func NewCallbackWorker(db *pgxpool.Pool, endpoints map[string]Endpoint, timeout time.Duration) *CallbackWorker {
	if timeout <= 0 {
		timeout = 5 * time.Second
	}
	configured := map[string]Endpoint{}
	for source, e := range endpoints {
		if strings.TrimSpace(e.BaseURL) != "" && len(e.Secret) > 0 {
			configured[source] = e
		}
	}
	return &CallbackWorker{db: db, endpoints: configured, client: &http.Client{Timeout: timeout}}
}

// Targets is the reachable source services.
func (w *CallbackWorker) Targets() int { return len(w.endpoints) }

const maxAttempts = 8

// Process claims and delivers a batch. Rows for an unconfigured source stay
// PENDING until that source is configured.
func (w *CallbackWorker) Process(ctx context.Context, owner string, limit int) error {
	if w == nil || len(w.endpoints) == 0 {
		return nil
	}
	if limit <= 0 {
		limit = 25
	}
	targets := make([]string, 0, len(w.endpoints))
	for t := range w.endpoints {
		targets = append(targets, t)
	}
	rows, err := w.db.Query(ctx, `WITH due AS (
		SELECT id FROM verification_outbox
		WHERE event_type=$1 AND delivery_target = ANY($4)
		  AND delivery_status IN ('PENDING','FAILED') AND next_attempt_at<=now()
		  AND (lease_expires_at IS NULL OR lease_expires_at<now())
		ORDER BY created_at LIMIT $2 FOR UPDATE SKIP LOCKED)
		UPDATE verification_outbox o SET lease_owner=$3, lease_expires_at=now()+interval '30 seconds', delivery_attempts=delivery_attempts+1, updated_at=now()
		FROM due WHERE o.id=due.id RETURNING o.id::text, o.delivery_target, o.payload, o.delivery_attempts`, CallbackEventType, limit, owner, targets)
	if err != nil {
		return err
	}
	type record struct {
		id, target string
		payload    []byte
		attempts   int
	}
	var records []record
	for rows.Next() {
		var r record
		if err = rows.Scan(&r.id, &r.target, &r.payload, &r.attempts); err != nil {
			rows.Close()
			return err
		}
		records = append(records, r)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, r := range records {
		if err = w.deliver(ctx, r.id, r.target, r.payload); err == nil {
			_, _ = w.db.Exec(ctx, `UPDATE verification_outbox SET delivery_status='DELIVERED', delivered_at=now(), lease_owner=NULL, lease_expires_at=NULL, last_error=NULL, updated_at=now() WHERE id::text=$1`, r.id)
			continue
		}
		status := "FAILED"
		if r.attempts >= maxAttempts {
			status = "DEAD_LETTER"
		}
		backoff := time.Duration(1<<min(r.attempts, 10)) * time.Minute
		_, _ = w.db.Exec(ctx, `UPDATE verification_outbox SET delivery_status=$2, next_attempt_at=now()+$3::interval, lease_owner=NULL, lease_expires_at=NULL, last_error='PROVIDER_CALLBACK_FAILED', updated_at=now() WHERE id::text=$1`,
			r.id, status, fmt.Sprintf("%d seconds", int64(backoff.Seconds())))
	}
	return nil
}

func (w *CallbackWorker) deliver(ctx context.Context, id, target string, payload []byte) error {
	endpoint := w.endpoints[target]
	path, ok := vi.DecisionPaths()[target]
	if !ok {
		return fmt.Errorf("no decision path for %s", target)
	}
	var event vi.DecisionEvent
	if err := json.Unmarshal(payload, &event); err != nil {
		return err
	}
	event.EventID = id
	body, err := json.Marshal(event)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, strings.TrimRight(endpoint.BaseURL, "/")+path, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if err = serviceauth.SignRequest(req, vi.VerificationService, endpoint.Secret, body, time.Now()); err != nil {
		return err
	}
	resp, err := w.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("provider decision callback returned status %d", resp.StatusCode)
	}
	return nil
}
