package main

import (
	"context"
	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
	"testing"
)

func TestCancellationRefundProjectionPreservesCancellationActor(t *testing.T) {
	fixture, parent, _, _ := paidFixture(t, true)
	vendor := parent.VendorOrders[0]
	ctx := context.Background()
	_, _, err := fixture.service.CancelByCustomer(ctx, fixture.customerID, vendor.ID, "CUSTOMER_CHANGED_MIND", vendor.Version)
	if err != nil {
		t.Fatalf("cancel: %v", err)
	}
	reloaded, err := fixture.service.GetForCustomer(ctx, fixture.customerID, parent.ID)
	if err != nil {
		t.Fatalf("read order: %v", err)
	}
	for _, current := range reloaded.VendorOrders {
		if current.ID != vendor.ID {
			continue
		}
		if current.Status != orders.VendorStatusCancelled || current.CancelledBy != string(orders.CancelByCustomer) {
			t.Fatalf("refund rewrote cancellation: status=%s actor=%s", current.Status, current.CancelledBy)
		}
		if current.RefundState != "REFUNDED" || current.RefundRefundedMinor <= 0 {
			t.Fatalf("refund projection missing: state=%s amount=%d", current.RefundState, current.RefundRefundedMinor)
		}
	}
}
