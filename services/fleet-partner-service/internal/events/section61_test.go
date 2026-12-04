package events

import (
	"context"
	"encoding/json"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/eventctx"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tracing"
)

func TestSection61NameRenamesAndStripsVersion(t *testing.T) {
	cases := map[string]string{
		"organization.activated.v1":                   "organization.activated",
		"organization.orders.order.confirmed.v1":      "transport_order.confirmed",
		"organization.provider_allocation.decided.v1": "wallet_allocation.decided",
		"organization.provider.suspended.v1":          "provider_membership.suspended",
		"organization.provider.membership_changed.v1": "organization.provider.membership_changed",
		"defect.reported.v1":                          "asset_defect.reported",
		"tracking_projection.gap_detected.v1":         "projection.gap_detected",
		"webhook.delivery_failed.v1":                  "webhook_delivery.failed",
		"fuel_transaction.anomaly_detected":           "fuel_transaction.anomaly_detected",
		"fuel_record.created.v1":                      "fuel_transaction.recorded",
	}
	for in, want := range cases {
		if got := Section61Name(in); got != want {
			t.Errorf("Section61Name(%q) = %q, want %q", in, got, want)
		}
		if again := Section61Name(Section61Name(in)); again != want {
			t.Errorf("Section61Name not idempotent for %q: %q", in, again)
		}
	}
}

func TestWireShapeAndDualShapeDecoding(t *testing.T) {
	env, err := NewEnvelope("organization.orders.order.confirmed.v1", 1, "order", "ord_1", 4, "org_1", "cor_1", map[string]any{"k": "v"}, false)
	if err != nil {
		t.Fatal(err)
	}
	wire := env.Wire()
	raw, _ := json.Marshal(wire)
	var generic map[string]any
	_ = json.Unmarshal(raw, &generic)
	for _, field := range []string{"eventId", "eventType", "schemaVersion", "occurredAt", "producer", "aggregate", "organizationId", "actor", "correlationId", "data", "metadata"} {
		if _, ok := generic[field]; !ok {
			t.Errorf("wire envelope missing %s: %s", field, raw)
		}
	}
	if _, ok := generic["payload"]; ok {
		t.Error("wire envelope must use data, not payload")
	}
	if wire.EventType != "transport_order.confirmed" || wire.Aggregate.Version != 4 {
		t.Fatalf("wire = %+v", wire)
	}
	// The wire shape decodes back into a registered consumed name.
	consumed := WireEnvelope{EventID: "evt_x", EventType: "trip.completed", SchemaVersion: 1,
		Producer: "driver-dispatch-delivery-service", Aggregate: WireAggregate{Type: "trip", ID: "trp_1", Version: 2},
		OrganizationID: "org_1", CorrelationID: "c", Data: json.RawMessage(`{"subjectReference":"trp_1","sourceVersion":2}`)}
	rawConsumed, _ := json.Marshal(consumed)
	var decoded Envelope
	if err := json.Unmarshal(rawConsumed, &decoded); err != nil {
		t.Fatal(err)
	}
	if decoded.EventType != "trip.completed.v1" || decoded.AggregateID != "trp_1" || decoded.AggregateVersion != 2 || string(decoded.Payload) == "" {
		t.Fatalf("decoded = %+v", decoded)
	}
	if err := ValidateEnvelope(decoded); err != nil {
		t.Fatalf("new-shape consumed event must validate: %v", err)
	}
	// The stored shape still decodes.
	storedRaw, _ := json.Marshal(env)
	var stored Envelope
	if err := json.Unmarshal(storedRaw, &stored); err != nil || stored.AggregateType != "order" || stored.EventType != env.EventType {
		t.Fatalf("stored decode = %+v, %v", stored, err)
	}
}

func TestEnrichFromContextThreadsActorRequestAndTrace(t *testing.T) {
	ctx := tenant.Into(context.Background(), tenant.Context{OrganizationID: "org_1", ActorType: tenant.ActorTypeOrganizationUser,
		ActorID: "stf_1", RequestID: "req_1", CorrelationID: "cor_9"})
	tc := tracing.New(true)
	ctx = tracing.WithContext(ctx, tc)
	env, _ := NewEnvelope("organization.activated.v1", 1, "organization", "org_1", 1, "org_1", "", nil, false)
	got := EnrichFromContext(ctx, env)
	if got.Actor.Type != eventctx.ActorStaff || got.Actor.ID != "stf_1" || got.RequestID != "req_1" ||
		got.CorrelationID != "cor_9" || got.Traceparent != tc.TraceParent() {
		t.Fatalf("enriched = %+v", got)
	}
	jobCtx := eventctx.ForJob(context.Background(), "job_1", "cor_j", "")
	gotJob := EnrichFromContext(jobCtx, env)
	if gotJob.Actor.Type != eventctx.ActorSystem || gotJob.CausationID != "job_1" || gotJob.CorrelationID != "cor_j" {
		t.Fatalf("job enriched = %+v", gotJob)
	}
	backfill := EnrichFromContext(eventctx.WithCause(context.Background(), eventctx.Cause{Backfill: true}), env)
	if !backfill.Metadata.Backfill {
		t.Fatal("backfill flag must propagate")
	}
	if fin := DefaultMetadata("invoice.issued.v1"); fin.RetentionClass != RetentionFinancial {
		t.Fatalf("invoice metadata = %+v", fin)
	}
}

func TestPatternsAndDeliveryClassification(t *testing.T) {
	if NormalizeEventPattern("organization.provider.*") != "provider_membership.*" {
		t.Fatal(NormalizeEventPattern("organization.provider.*"))
	}
	if !MatchesEventPattern("shipment.*", "shipment.delivered") || MatchesEventPattern("shipment.*", "shipments.x") {
		t.Fatal("family matching wrong")
	}
	for status, want := range map[int]string{200: "ok", 202: "ok", 204: "ok", 400: "perm", 409: "perm", 408: "retry", 429: "retry", 500: "retry", 503: "retry"} {
		r := ClassifyDeliveryStatus(status)
		got := "retry"
		if r.Accepted {
			got = "ok"
		} else if r.Permanent {
			got = "perm"
		}
		if got != want {
			t.Errorf("status %d = %s, want %s", status, got, want)
		}
	}
	if _, err := ParseSubscriptions("wallet|http://x:1/api|*", map[string][]byte{"wallet": []byte("s")}); err == nil {
		t.Fatal("a base URL with a path must be refused")
	}
	subs, err := ParseSubscriptions("payment-wallet-service|http://localhost:8105|organization.provider_allocation.*,invoice.issued.v1", map[string][]byte{"payment-wallet-service": []byte("s")})
	if err != nil || len(subs) != 1 || subs[0].Patterns[0] != "wallet_allocation.*" || subs[0].Patterns[1] != "invoice.issued" {
		t.Fatalf("subs = %+v, %v", subs, err)
	}
}
