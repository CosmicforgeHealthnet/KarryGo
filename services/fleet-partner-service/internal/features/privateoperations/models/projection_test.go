package models

import (
	"testing"

	shipments "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/models"
)

func TestAggregateOrderOutcome(t *testing.T) {
	cases := []struct {
		in   []string
		want string
	}{
		{[]string{"COMPLETED", "COMPLETED"}, OutcomeCompleted},
		{[]string{"COMPLETED", "FAILED"}, OutcomePartial},
		{[]string{"FAILED", "FAILED"}, OutcomeFailed},
		{[]string{"CANCELLED", "CANCELLED"}, OutcomeCancelled},
		{[]string{"COMPLETED", "IN_TRANSIT"}, OutcomeActive},
		{[]string{"ASSIGNED", "PLANNED"}, OutcomeAssigned},
		{[]string{"FAILED", "CANCELLED"}, ""},
	}
	for _, tc := range cases {
		if got := AggregateOrderOutcome(tc.in); got != tc.want {
			t.Fatalf("AggregateOrderOutcome(%v)=%s want %s", tc.in, got, tc.want)
		}
	}
}

func TestGapSafePaths(t *testing.T) {
	if got := ShipmentProjectionPath("ASSIGNED", ""); len(got) != 0 {
		t.Fatalf("unknown outcome advanced shipment: %v", got)
	}
}

// TestShipmentMilestoneMapping maps Section 58.6 execution statuses.
func TestShipmentMilestoneMapping(t *testing.T) {
	cases := []struct{ from, status, want string }{
		{shipments.ShipmentInTransit, "AT_HUB", shipments.ShipmentAtHub},
		{shipments.ShipmentAtHub, "OUT_FOR_DELIVERY", shipments.ShipmentOutForDelivery},
		{shipments.ShipmentOutForDelivery, "DELIVERED", shipments.ShipmentDelivered},
		{shipments.ShipmentInTransit, "DELIVERED", ""}, // completes through the outcome path
		{shipments.ShipmentOutForDelivery, "DELIVERY_FAILED", shipments.ShipmentDeliveryFailed},
		{shipments.ShipmentDeliveryFailed, "RETURNING", shipments.ShipmentReturning},
		{shipments.ShipmentReturning, "RETURNED", shipments.ShipmentReturned},
		{shipments.ShipmentPlanned, "AT_HUB", ""},
	}
	for _, c := range cases {
		if got := ShipmentMilestone(c.from, c.status); got != c.want {
			t.Errorf("ShipmentMilestone(%s, %s) = %q, want %q", c.from, c.status, got, c.want)
		}
	}
	if NormalizeExecutionStatus("", "AT_HUB") != OutcomeActive || NormalizeExecutionStatus("", "RETURNED") != OutcomeFailed {
		t.Fatal("milestone outcomes")
	}
	if AggregateOrderOutcome([]string{shipments.ShipmentDelivered}) != OutcomeCompleted {
		t.Fatal("a delivered shipment completes the order")
	}
}
