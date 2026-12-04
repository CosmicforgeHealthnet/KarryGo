package events

import (
	"context"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/eventctx"
)

func TestSection66SchemaVersionSupport(t *testing.T) {
	if !IsFutureSchemaVersion("trip.completed.v1", 2) || IsFutureSchemaVersion("trip.completed.v1", 1) {
		t.Fatal("a v1 event type supports exactly schema version 1")
	}
	known := func(name string) bool { return name == "trip.completed.v1" }
	if !IsFutureVersionName("trip.completed.v2", known) {
		t.Fatal("trip.completed.v2 is a future revision of a known family")
	}
	if IsFutureVersionName("trip.completed.v1", known) || IsFutureVersionName("invented.thing.v3", known) {
		t.Fatal("known or unrelated names are not future revisions")
	}
}

func TestSection66ContextForInboundPropagatesBackfill(t *testing.T) {
	live := ContextForInbound(context.Background(), Envelope{EventID: "evt_live", CorrelationID: "cor_1"})
	if cause := eventctx.Resolve(live); cause.Backfill || cause.CausationID != "evt_live" || cause.CorrelationID != "cor_1" {
		t.Fatalf("live cause = %+v", cause)
	}
	replayed := ContextForInbound(context.Background(), Envelope{EventID: "evt_old", Metadata: EnvelopeMetadata{Backfill: true}})
	enriched := EnrichFromContext(replayed, Envelope{EventType: "x.y.v1"})
	if !enriched.Metadata.Backfill || enriched.CausationID != "evt_old" || enriched.Actor.Type != eventctx.ActorSystem {
		t.Fatalf("derived envelope = %+v", enriched)
	}
}
