// Package eventctx carries the Section 61 envelope context (actor, request,
// causation, trace and backfill) from an HTTP request or a durable job down
// to the transactional outbox, without every publish call site having to pass
// it explicitly.
//
// Resolution order used by the outbox (see events.OutboxRepository.Append):
// an explicit Cause stored with WithCause wins; otherwise the tenant context
// (organization user / API client / service) of an HTTP request supplies the
// actor and request id; otherwise the actor is "system". The trace parent
// comes from the tracing context. Nothing here reads a database.
package eventctx

import (
	"context"
	"strings"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tracing"
)

// Actor types used on the Section 61 envelope.
const (
	ActorStaff    = "staff"
	ActorProvider = "provider"
	ActorService  = "service"
	ActorSystem   = "system"
	ActorCustomer = "customer"
	ActorOperator = "operator"
)

// Cause is the explicit envelope context of a piece of work.
type Cause struct {
	ActorType     string
	ActorID       string
	RequestID     string
	CorrelationID string
	// CausationID is the event id or command/job id that caused the work.
	CausationID string
	Traceparent string
	// Backfill marks events produced by an operator replay/backfill run.
	Backfill bool
}

type causeKey struct{}

// WithCause stores an explicit cause. Empty fields fall back to the request
// or system defaults at resolution time.
func WithCause(ctx context.Context, cause Cause) context.Context {
	return context.WithValue(ctx, causeKey{}, cause)
}

// ForJob returns a context whose events are attributed to a durable job: the
// actor is the system, the causation id is the job's own causation (or the
// job id when it has none) and the correlation id is the job's.
func ForJob(ctx context.Context, jobID, correlationID, causationID string) context.Context {
	cause := Cause{ActorType: ActorSystem, CorrelationID: correlationID, CausationID: causationID}
	if cause.CausationID == "" {
		cause.CausationID = jobID
	}
	if existing, ok := ctx.Value(causeKey{}).(Cause); ok && existing.Backfill {
		cause.Backfill = true
	}
	return WithCause(ctx, cause)
}

// Resolve computes the effective cause for ctx.
func Resolve(ctx context.Context) Cause {
	var out Cause
	if explicit, ok := ctx.Value(causeKey{}).(Cause); ok {
		out = explicit
	}
	if t, ok := tenant.From(ctx); ok {
		if out.ActorType == "" {
			out.ActorType = actorFromTenant(t.ActorType)
			if out.ActorID == "" {
				out.ActorID = t.ActorID
			}
		}
		if out.RequestID == "" {
			out.RequestID = t.RequestID
		}
		if out.CorrelationID == "" {
			out.CorrelationID = t.CorrelationID
		}
	}
	if out.ActorType == "" {
		out.ActorType = ActorSystem
	}
	if out.Traceparent == "" {
		if tc, ok := tracing.FromContext(ctx); ok && !tc.IsZero() {
			out.Traceparent = tc.TraceParent()
		}
	}
	return out
}

func actorFromTenant(actorType tenant.ActorType) string {
	switch actorType {
	case tenant.ActorTypeOrganizationUser:
		return ActorStaff
	case tenant.ActorTypeOrganizationAPIClient, tenant.ActorTypePlatformService:
		return ActorService
	case tenant.ActorTypeSystem, "":
		return ActorSystem
	}
	value := strings.ToLower(string(actorType))
	if strings.Contains(value, "provider") {
		return ActorProvider
	}
	return ActorService
}
