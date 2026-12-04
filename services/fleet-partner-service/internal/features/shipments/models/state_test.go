package models

import "testing"

// TestShipmentMilestoneMatrix pins the Section 58.6 delivery matrix.
func TestShipmentMilestoneMatrix(t *testing.T) {
	allowed := [][2]string{
		{ShipmentReady, ShipmentManifested}, {ShipmentManifested, ShipmentPickedUp}, {ShipmentPickedUp, ShipmentInTransit},
		{ShipmentInTransit, ShipmentAtHub}, {ShipmentAtHub, ShipmentInTransit}, {ShipmentAtHub, ShipmentOutForDelivery},
		{ShipmentInTransit, ShipmentOutForDelivery}, {ShipmentOutForDelivery, ShipmentDelivered},
		{ShipmentOutForDelivery, ShipmentDeliveryFailed}, {ShipmentDeliveryFailed, ShipmentOutForDelivery},
		{ShipmentDeliveryFailed, ShipmentReturning}, {ShipmentReturning, ShipmentReturned},
		{ShipmentInTransit, ShipmentException}, {ShipmentException, ShipmentOutForDelivery},
	}
	for _, edge := range allowed {
		if !CanTransitionShipment(edge[0], edge[1]) {
			t.Errorf("%s -> %s must be allowed", edge[0], edge[1])
		}
	}
	refused := [][2]string{
		{ShipmentDraft, ShipmentManifested}, {ShipmentPickedUp, ShipmentDelivered}, {ShipmentInTransit, ShipmentDelivered},
		{ShipmentDelivered, ShipmentException}, {ShipmentReturned, ShipmentInTransit}, {ShipmentReturning, ShipmentOutForDelivery},
		{ShipmentAtHub, ShipmentDelivered},
	}
	for _, edge := range refused {
		if CanTransitionShipment(edge[0], edge[1]) {
			t.Errorf("%s -> %s must be refused", edge[0], edge[1])
		}
	}
	for _, status := range ShipmentStatuses() {
		if TerminalShipment(status) && len(shipmentTransitions[status]) != 0 {
			t.Errorf("terminal %s has exits", status)
		}
	}
	if !TerminalShipment(ShipmentDelivered) || !TerminalShipment(ShipmentReturned) {
		t.Fatal("DELIVERED and RETURNED are terminal")
	}
}
