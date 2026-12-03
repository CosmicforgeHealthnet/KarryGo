package chat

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

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/outbox"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// SetFeed switches the trips customer-rider chat triggers (migration 000081)
// on or off for every connection. The service calls it at startup with
// whether chat is configured, so a deployment without chat writes nothing.
func SetFeed(ctx context.Context, db *pgxpool.Pool, on bool) error {
	_, err := db.Exec(ctx, `UPDATE dispatch_chat_settings SET enabled = $1 WHERE id`, on)
	return err
}

// OutboxWorker delivers dispatch_chat_outbox rows to communication-service as
// platform event envelopes, signed with the service HMAC. 2xx and 409 settle
// a row; 400 is a permanent refusal and dead-letters it; anything else
// retries with backoff.
type OutboxWorker struct {
	DB     *pgxpool.Pool
	URL    string
	Secret []byte
	Client *http.Client
}

type chatRow struct {
	ID, TripID, EventType string
	Version               int64
	Payload               json.RawMessage
	Occurred              time.Time
}

// Run delivers until ctx ends.
func (w *OutboxWorker) Run(ctx context.Context) {
	if w.Client == nil {
		w.Client = &http.Client{Timeout: 10 * time.Second}
	}
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			_ = w.RunBatch(ctx)
		}
	}
}

// RunBatch delivers one batch of due rows.
func (w *OutboxWorker) RunBatch(ctx context.Context) error {
	rows, err := w.DB.Query(ctx, `UPDATE dispatch_chat_outbox SET lease_until=now()+interval '30 seconds',attempts=attempts+1
		WHERE id IN (SELECT id FROM dispatch_chat_outbox WHERE delivered_at IS NULL AND dead_lettered_at IS NULL AND attempts<12
			AND available_at<=now() AND (lease_until IS NULL OR lease_until<now()) ORDER BY occurred_at FOR UPDATE SKIP LOCKED LIMIT 25)
		RETURNING id::text,trip_id::text,event_type,event_version,payload,occurred_at`)
	if err != nil {
		return err
	}
	var batch []chatRow
	for rows.Next() {
		var r chatRow
		if err := rows.Scan(&r.ID, &r.TripID, &r.EventType, &r.Version, &r.Payload, &r.Occurred); err != nil {
			rows.Close()
			return err
		}
		batch = append(batch, r)
	}
	rows.Close()
	for _, r := range batch {
		// Shop orders have Vendor Service's chat and fleets' private jobs the
		// fleet chat; their links exist by now (the trip has committed).
		var skip bool
		if err := w.DB.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM trips t JOIN commerce_missions m ON m.booking_id = t.booking_id WHERE t.id = $1::uuid)
			OR EXISTS (SELECT 1 FROM dispatch_private_execution_mappings WHERE canonical_trip_id = $1::uuid)`, r.TripID).Scan(&skip); err != nil {
			continue
		}
		if skip {
			_, _ = w.DB.Exec(ctx, `UPDATE dispatch_chat_outbox SET delivered_at=now(),lease_until=NULL,last_error='skipped: shop order or private job' WHERE id=$1`, r.ID)
			continue
		}
		err := w.deliver(ctx, r)
		var permanent *permanentError
		switch {
		case err == nil:
			_, _ = w.DB.Exec(ctx, `UPDATE dispatch_chat_outbox SET delivered_at=now(),lease_until=NULL,last_error=NULL WHERE id=$1`, r.ID)
		case errors.As(err, &permanent):
			_, _ = w.DB.Exec(ctx, `UPDATE dispatch_chat_outbox SET dead_lettered_at=now(),lease_until=NULL,last_error=$2 WHERE id=$1`, r.ID, err.Error())
		default:
			_, _ = w.DB.Exec(ctx, `UPDATE dispatch_chat_outbox SET lease_until=NULL,available_at=now()+LEAST(attempts,10)*interval '10 seconds',
				last_error=$2,dead_lettered_at=CASE WHEN attempts>=12 THEN now() ELSE NULL END WHERE id=$1`, r.ID, err.Error())
		}
	}
	return nil
}

type permanentError struct{ msg string }

func (e *permanentError) Error() string { return e.msg }

func (w *OutboxWorker) deliver(ctx context.Context, r chatRow) error {
	var ref struct {
		SourceRef string `json:"sourceRef"`
	}
	if json.Unmarshal(r.Payload, &ref) != nil || r.Version < 1 {
		return &permanentError{"chat payload invalid"}
	}
	body, err := json.Marshal(outbox.Envelope{
		EventID: r.ID, EventType: r.EventType, SchemaVersion: 1, AggregateType: "DeliveryChat", AggregateID: ref.SourceRef,
		AggregateVersion: r.Version, OccurredAt: r.Occurred.UTC(), Producer: "driver-dispatch-delivery-service", Payload: r.Payload,
	})
	if err != nil {
		return &permanentError{"chat envelope encode failed"}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, strings.TrimRight(w.URL, "/")+"/internal/communication/v1/events", bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", r.ID)
	if err = serviceauth.SignRequest(req, "driver-dispatch-delivery-service", w.Secret, body, time.Now().UTC()); err != nil {
		return err
	}
	client := w.Client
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
		return &permanentError{"communication-service refused the event"}
	}
	return fmt.Errorf("communication-service returned http_%d", resp.StatusCode)
}
