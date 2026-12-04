package events

import (
	"encoding/json"
	"testing"
)

// TestSection61NameForUsesThePayload proves the payload-qualified rules
// (X3, ADR-019) name each fact by what the change already records, and fall
// back to the plain rename when the payload qualifies nothing.
func TestSection61NameForUsesThePayload(t *testing.T) {
	cases := []struct {
		stored  string
		payload map[string]any
		want    string
	}{
		{"organization.approval.decided.v1", map[string]any{"status": "APPROVED"}, "approval.approved"},
		{"organization.approval.decided.v1", map[string]any{"status": "REJECTED"}, "approval.rejected"},
		{"organization.approval.decided.v1", map[string]any{"status": "PENDING", "stepCompleted": true}, "approval.step_completed"},
		{"organization.approval.decided.v1", map[string]any{"status": "PENDING", "stepCompleted": false}, "approval.decided"},
		{"geofence.triggered.v1", map[string]any{"eventRule": "ENTER"}, "geofence.entered"},
		{"geofence.triggered.v1", map[string]any{"eventRule": "EXIT"}, "geofence.exited"},
		{"geofence.triggered.v1", map[string]any{"eventRule": "DWELL"}, "geofence.dwell_exceeded"},
		{"geofence.triggered.v1", map[string]any{"eventRule": "ROUTE_DEVIATION"}, "geofence.triggered"},
		{"tracking_projection.updated.v1", map[string]any{"change": "CREATED"}, "trip_projection.created"},
		{"tracking_projection.updated.v1", map[string]any{"change": "LOCATION_UPDATED"}, "trip_projection.location_updated"},
		{"tracking_projection.updated.v1", map[string]any{"change": ""}, "trip_projection.updated"},
		{"claim.updated.v1", map[string]any{"status": "SETTLED", "previousStatus": "APPROVED"}, "claim.settled"},
		{"claim.updated.v1", map[string]any{"status": "APPROVED", "previousStatus": "APPROVED"}, "claim.updated"},
		{"organization.customer_credit.hold_changed.v1", map[string]any{"blocking": true, "previousBlocking": false}, "customer.credit_hold_created"},
		{"organization.customer_credit.hold_changed.v1", map[string]any{"blocking": false, "previousBlocking": true}, "customer.credit_hold_lifted"},
		{"organization.customer_credit.hold_changed.v1", map[string]any{"blocking": false, "previousBlocking": false}, "customer_credit.hold_changed"},
		{"package.status_changed.v1", map[string]any{"status": "RECEIVED", "previousStatus": "IN_TRANSIT"}, "package.unloaded"},
		{"package.status_changed.v1", map[string]any{"status": "RECEIVED", "previousStatus": "CREATED"}, "package.status_changed"},
		{"stock_movement.recorded.v1", map[string]any{"movementType": "ADJUSTMENT_OUT"}, "stock.adjusted"},
		{"stock_movement.recorded.v1", map[string]any{"movementType": "ISSUE"}, "stock.moved"},
		{"fleet.finance.projection.reconciled.v1", map[string]any{"reconciliationStatus": "DEAD_LETTER"}, "wallet_projection.reconciliation_failed"},
		{"fleet.finance.projection.reconciled.v1", map[string]any{"reconciliationStatus": "IDLE"}, "fleet.finance.projection.reconciled"},
		{"webhook.delivery_failed.v1", map[string]any{"status": "DEAD_LETTERED"}, "webhook_delivery.dead_lettered"},
		{"webhook.delivery_failed.v1", map[string]any{"status": "RETRY_SCHEDULED"}, "webhook_delivery.failed"},
		{"notification_rule.updated.v1", map[string]any{"enabled": false, "previousEnabled": true}, "notification_rule.disabled"},
		{"notification_rule.updated.v1", map[string]any{"enabled": false, "previousEnabled": false}, "notification_rule.updated"},
		{"organization.orders.order.status_changed.v1", map[string]any{"status": "IN_PROGRESS", "previousStatus": "ASSIGNED"}, "transport_order.in_execution"},
		{"shipment.status_projected.v1", map[string]any{"status": "OUT_FOR_DELIVERY"}, "shipment.out_for_delivery"},
		{"shipment.status_projected.v1", map[string]any{"status": "COMPLETED"}, "shipment.status_projected"},
		{"organization.sla.outcome_recorded.v1", map[string]any{"outcome": "MISSED"}, "sla.breached"},
		{"organization.sales_lead.status_changed.v1", map[string]any{"status": "DISQUALIFIED"}, "lead.lost"},
		{"organization.provider_allocation.decided.v1", map[string]any{"status": "APPROVED"}, "wallet_allocation.approved"},
		{"organization.provider_allocation.decided.v1", map[string]any{"status": "REJECTED"}, "wallet_allocation.decided"},
		{"support_case_projection.updated.v1", map[string]any{"status": "RESOLVED", "previousStatus": "OPEN"}, "support_case.resolved"},
		{"incident.created.v1", map[string]any{}, "incident.reported"},
	}
	for _, c := range cases {
		raw, _ := json.Marshal(c.payload)
		if got := Section61NameFor(c.stored, raw); got != c.want {
			t.Errorf("Section61NameFor(%s, %s) = %q, want %q", c.stored, raw, got, c.want)
		}
	}
	// Garbage payloads fall back to the plain rename instead of failing.
	if got := Section61NameFor("geofence.triggered.v1", []byte("not json")); got != "geofence.triggered" {
		t.Errorf("non-JSON payload = %q", got)
	}
}

// TestWireUsesTheQualifiedName proves the wire envelope carries the
// payload-qualified name.
func TestWireUsesTheQualifiedName(t *testing.T) {
	env, err := NewEnvelope("geofence.triggered.v1", 1, "geofence", "geo_1", 3, "org_1", "cor_1", map[string]any{"eventRule": "EXIT"}, false)
	if err != nil {
		t.Fatal(err)
	}
	if got := env.Wire().EventType; got != "geofence.exited" {
		t.Fatalf("wire event type = %q, want geofence.exited", got)
	}
}
