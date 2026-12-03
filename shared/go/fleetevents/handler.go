package fleetevents

import (
	"context"
	"errors"
	"io"
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

// Standard outcomes recorded in the inbox. Processors may record their own,
// more specific outcomes; these are the shared vocabulary.
const (
	OutcomeApplied = "APPLIED"
	// OutcomeIgnored means the event is valid but does not concern this
	// service (an unknown type, another service category, a status that
	// changes nothing here). Ignoring is the contract's answer to an unknown
	// type: 200, never a rejection.
	OutcomeIgnored = "IGNORED"
	// OutcomeRecorded means the event was stored for audit/analytics only.
	OutcomeRecorded = "RECORDED"
)

// Processor applies one event and reports what it did. Return a Permanent
// error for an event that can never succeed (it is dead-lettered by Fleet);
// any other error is retried.
type Processor func(ctx context.Context, env Envelope) (string, error)

type permanentError struct{ err error }

func (p permanentError) Error() string { return p.err.Error() }
func (p permanentError) Unwrap() error { return p.err }

// Permanent marks err as not retryable.
func Permanent(err error) error {
	if err == nil {
		return nil
	}
	return permanentError{err: err}
}

// IsPermanent reports whether err was marked Permanent.
func IsPermanent(err error) bool {
	var p permanentError
	return errors.As(err, &p)
}

// Handler serves POST IngestPath.
type Handler struct {
	inbox     *Inbox
	process   Processor
	consumer  string
	logf      func(format string, args ...any)
	allowFrom map[string]bool
}

// NewHandler builds the receiver. consumer names the receiving service in
// logs. Only Producer may call it.
func NewHandler(consumer string, inbox *Inbox, process Processor) (*Handler, error) {
	if inbox == nil || process == nil {
		return nil, errors.New("fleetevents: handler needs an inbox and a processor")
	}
	return &Handler{inbox: inbox, process: process, consumer: consumer, logf: log.Printf,
		allowFrom: map[string]bool{Producer: true}}, nil
}

// Register mounts the route at the root of router behind service HMAC
// authentication. The caller decides whether to call this at all (the
// service's feature flag).
func Register(router gin.IRouter, secrets serviceauth.Secrets, handler *Handler) {
	verifier := serviceauth.NewVerifier(secrets, 5*time.Minute)
	router.POST(IngestPath, serviceauth.Middleware(verifier), handler.Serve)
}

// Serve handles one delivery.
func (h *Handler) Serve(c *gin.Context) {
	caller, _ := c.Get("service_name")
	if name, _ := caller.(string); !h.allowFrom[name] {
		httpx.RespondError(c, apperrors.Forbidden("Service is not allowed to deliver Fleet events.", nil))
		return
	}
	body, err := io.ReadAll(io.LimitReader(c.Request.Body, MaxBodyBytes+1))
	if err != nil {
		httpx.RespondError(c, apperrors.BadRequest("The event body could not be read.", err))
		return
	}
	if len(body) > MaxBodyBytes {
		httpx.RespondError(c, apperrors.New(http.StatusRequestEntityTooLarge, "payload_too_large", "The event is too large.", nil))
		return
	}
	env, err := Decode(body)
	if err != nil {
		httpx.RespondError(c, apperrors.BadRequest("The event envelope is invalid.", err))
		return
	}
	ctx := c.Request.Context()
	seen, outcome, err := h.inbox.Seen(ctx, env.EventID)
	if err != nil {
		h.logf("fleet events (%s): inbox lookup %s: %v", h.consumer, env.EventID, err)
		httpx.RespondError(c, apperrors.Unavailable("The event could not be recorded.", nil))
		return
	}
	if seen {
		c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"accepted": true, "duplicate": true, "outcome": outcome}})
		return
	}
	outcome, err = h.process(ctx, env)
	if err != nil {
		if IsPermanent(err) {
			h.logf("fleet events (%s): rejected %s %s: %v", h.consumer, env.Name(), env.EventID, err)
			httpx.RespondError(c, apperrors.New(http.StatusUnprocessableEntity, "event_rejected", "The event cannot be applied.", nil))
			return
		}
		h.logf("fleet events (%s): retryable failure %s %s: %v", h.consumer, env.Name(), env.EventID, err)
		httpx.RespondError(c, apperrors.Unavailable("The event could not be applied yet.", nil))
		return
	}
	if outcome == "" {
		outcome = OutcomeApplied
	}
	if _, err := h.inbox.Record(ctx, nil, env, outcome); err != nil {
		// The effect committed but the dedupe row did not; the redelivery Fleet
		// sends after this 5xx re-runs an idempotent processor and records it.
		h.logf("fleet events (%s): inbox record %s: %v", h.consumer, env.EventID, err)
		httpx.RespondError(c, apperrors.Unavailable("The event could not be recorded.", nil))
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"accepted": true, "duplicate": false, "outcome": outcome}})
}
