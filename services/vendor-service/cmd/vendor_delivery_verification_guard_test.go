package main

import (
	"context"
	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
	"errors"
	"testing"
)

func TestVendorDeliveryCannotBeAssertedWithoutReceiverVerification(t *testing.T) {

	f := buildSection17EFixture(t, false, true)
	ctx := context.Background()
	parent, _, err := f.service.CreateFromQuote(ctx, f.customerID, f.quoteID, f.finger)
	if err != nil {
		t.Fatal(err)
	}
	order := f.vendorOrderFor(t, parent, f.env.businessA)
	// Put the order at the precise boundary where the old vendor endpoint let
	// staff bypass the canonical rider's customer-code verification.
	if _, err = f.env.pool.Exec(ctx, "UPDATE commerce_vendor_orders SET status='DELIVERING',vendor_own_delivery_state='DISPATCHED' WHERE id=$1", order.ID); err != nil {
		t.Fatal(err)
	}
	actor := f.actor(f.staffA, f.env.businessA)
	for _, transition := range []orders.Transition{orders.TransitionDelivered, orders.TransitionDeliver} {
		_, _, err = f.service.Advance(ctx, actor, order.ID, transition, "", order.Version)
		if !errors.Is(err, orders.ErrDeliveryVerificationRequired) {
			t.Fatalf("%s: got %v", transition, err)
		}
	}
	after, err := f.service.GetForVendor(ctx, actor, order.ID)
	if err != nil {
		t.Fatal(err)
	}
	if after.Status != orders.VendorStatusDelivering || after.Version != order.Version {
		t.Fatalf("refused completion changed order: %s version %d", after.Status, after.Version)
	}
	t.Run("verified projection preserves sibling aggregation", TestSection17EOrders_VendorOrdersRunIndependentlyAndParentAggregates)
}
