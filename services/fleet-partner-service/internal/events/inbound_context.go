package events

import (
	"context"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/eventctx"
)

// ContextForInbound returns the context a consumer runs an inbound event's
// handler under (Section 66 EVT-004). Events this service derives while
// applying the inbound event are caused by it (causationId = its event id,
// same correlation id), and when the inbound event is a backfill/replay the
// derived events are marked backfill too: the outbox copies the flag onto
// metadata.backfill and the delivery rows, and organization webhook fan-out
// suppresses backfilled events, so a replay updates projections without
// raising a second live alert or notification. An explicit cause already on
// ctx keeps its own actor/request; a backfill flag is never cleared.
func ContextForInbound(ctx context.Context, envelope Envelope) context.Context {
	cause := eventctx.Resolve(ctx)
	if cause.CorrelationID == "" {
		cause.CorrelationID = envelope.CorrelationID
	}
	if cause.CausationID == "" {
		cause.CausationID = envelope.EventID
	}
	if envelope.Metadata.Backfill {
		cause.Backfill = true
	}
	// Resolve filled defaults (actor "system", trace parent); keep the actor
	// empty so the outbox still applies its own tenant/system resolution.
	if cause.ActorType == eventctx.ActorSystem && cause.ActorID == "" {
		cause.ActorType = ""
	}
	return eventctx.WithCause(ctx, cause)
}
