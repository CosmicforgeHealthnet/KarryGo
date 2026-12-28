// Package chat is hauling's part of customer-driver chat and calls on CF
// Meet through communication-service: the outbox worker that delivers the
// booking chat events (migration 037), and the truck driver's sign-in check
// for the shared driver chat routes (commcontract/driverchat).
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

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"

	providerauthmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/models"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/commcontract/driverchat"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/outbox"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// Target is the hauling_domain_outbox target of chat events.
const Target = "communication-service"

const serviceName = "driver-hauling-service"

// OutboxWorker delivers chat rows to communication-service as platform event
// envelopes, signed with the service HMAC. 2xx and 409 settle a row; 400 is a
// permanent refusal and dead-letters it; anything else retries with backoff.
type OutboxWorker struct {
	DB     *pgxpool.Pool
	URL    string
	Secret []byte
	Client *http.Client
}

type row struct {
	ID, AggregateID, EventType string
	Version                    int64
	Payload                    json.RawMessage
	Occurred                   time.Time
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
	rows, err := w.DB.Query(ctx, `UPDATE hauling_domain_outbox SET lease_owner='hauling-chat-outbox',lease_until=now()+interval '30 seconds',attempts=attempts+1
		WHERE id IN (SELECT id FROM hauling_domain_outbox WHERE target=$1 AND delivered_at IS NULL AND dead_lettered_at IS NULL AND attempts<12
			AND available_at<=now() AND (lease_until IS NULL OR lease_until<now()) ORDER BY occurred_at FOR UPDATE SKIP LOCKED LIMIT 25)
		RETURNING id::text,aggregate_id::text,event_type,event_version,payload,occurred_at`, Target)
	if err != nil {
		return err
	}
	var batch []row
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.ID, &r.AggregateID, &r.EventType, &r.Version, &r.Payload, &r.Occurred); err != nil {
			rows.Close()
			return err
		}
		batch = append(batch, r)
	}
	rows.Close()
	for _, r := range batch {
		// A fleet's private job has the fleet chat; its mapping exists by now
		// (the booking has committed).
		var private bool
		if err := w.DB.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM hauling_private_execution_mappings WHERE canonical_booking_id = $1::uuid)`, r.AggregateID).Scan(&private); err != nil {
			continue
		}
		if private {
			_, _ = w.DB.Exec(ctx, `UPDATE hauling_domain_outbox SET delivered_at=now(),lease_owner=NULL,lease_until=NULL,last_error='skipped: private job' WHERE id=$1`, r.ID)
			continue
		}
		err := w.deliver(ctx, r)
		var permanent *permanentError
		switch {
		case err == nil:
			_, _ = w.DB.Exec(ctx, `UPDATE hauling_domain_outbox SET delivered_at=now(),lease_owner=NULL,lease_until=NULL,last_error=NULL WHERE id=$1`, r.ID)
		case errors.As(err, &permanent):
			_, _ = w.DB.Exec(ctx, `UPDATE hauling_domain_outbox SET dead_lettered_at=now(),lease_owner=NULL,lease_until=NULL,last_error=$2 WHERE id=$1`, r.ID, err.Error())
		default:
			_, _ = w.DB.Exec(ctx, `UPDATE hauling_domain_outbox SET lease_owner=NULL,lease_until=NULL,available_at=now()+LEAST(attempts,10)*interval '10 seconds',
				last_error=$2,dead_lettered_at=CASE WHEN attempts>=12 THEN now() ELSE NULL END WHERE id=$1`, r.ID, err.Error())
		}
	}
	return nil
}

type permanentError struct{ msg string }

func (e *permanentError) Error() string { return e.msg }

func (w *OutboxWorker) deliver(ctx context.Context, r row) error {
	var ref struct {
		SourceRef string `json:"sourceRef"`
	}
	if json.Unmarshal(r.Payload, &ref) != nil || r.Version < 1 {
		return &permanentError{"chat payload invalid"}
	}
	body, err := json.Marshal(outbox.Envelope{
		EventID: r.ID, EventType: r.EventType, SchemaVersion: 1, AggregateType: "HaulChat", AggregateID: ref.SourceRef,
		AggregateVersion: r.Version, OccurredAt: r.Occurred.UTC(), Producer: serviceName, Payload: r.Payload,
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
	if err = serviceauth.SignRequest(req, serviceName, w.Secret, body, time.Now().UTC()); err != nil {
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

// Providers reads a truck driver.
type Providers interface {
	GetByID(ctx context.Context, id string) (providerauthmodels.Provider, error)
}

// Sessions reads a truck driver's sign-in session.
type Sessions interface {
	GetByID(ctx context.Context, id string) (providerauthmodels.RefreshSession, error)
}

// Admit lets a truck driver chat only while their session is live and their
// account active, so signing out or a suspension cuts chat off at once.
func Admit(providers Providers, sessions Sessions) driverchat.Admit {
	signedOut := apperrors.Unauthorized("Your session has ended. Please sign in again.", nil)
	return func(ctx context.Context, driverID, sessionID string) (string, error) {
		if sessionID == "" {
			return "", signedOut
		}
		var app *apperrors.Error
		session, err := sessions.GetByID(ctx, sessionID)
		if errors.As(err, &app) {
			return "", signedOut
		}
		if err != nil {
			return "", apperrors.Unavailable("Chat is temporarily unavailable.", err)
		}
		if session.ProviderID != driverID || !session.IsActive(time.Now()) {
			return "", signedOut
		}
		provider, err := providers.GetByID(ctx, driverID)
		if errors.As(err, &app) {
			return "", signedOut
		}
		if err != nil {
			return "", apperrors.Unavailable("Chat is temporarily unavailable.", err)
		}
		if provider.Status != providerauthmodels.ProviderStatusActive {
			return "", apperrors.Forbidden("Chat is not available on this account.", nil)
		}
		return provider.FirstName, nil
	}
}

// Who reads the driver and session the bearer token named.
func Who(c *gin.Context) (string, string, bool) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return "", "", false
	}
	return claims.Subject, claims.SessionID, true
}
