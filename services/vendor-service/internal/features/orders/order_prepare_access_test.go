package orders

import "testing"

func TestPrepareViewHidesEveryAmount(t *testing.T) {
	o := VendorOrder{
		ProductSubtotalMinor: 5000, CustomerPayableMinor: 6000, VendorPayableMinor: 4500,
		DeliveryCustomerMinor: 800, RefundAllocatedMinor: 100, PromotionSnapshot: []byte(`{}`),
		Allocations: []Allocation{{}},
		Lines:       []OrderLine{{UnitPriceMinor: 2500, QuotedTotalMinor: 5000, TaxAllocatedMinor: 50, Quantity: 2}},
	}
	prepareView(&o)
	if o.ProductSubtotalMinor != 0 || o.CustomerPayableMinor != 0 || o.VendorPayableMinor != 0 ||
		o.DeliveryCustomerMinor != 0 || o.RefundAllocatedMinor != 0 || o.PromotionSnapshot != nil || o.Allocations != nil {
		t.Fatalf("order amounts left visible: %+v", o)
	}
	l := o.Lines[0]
	if l.UnitPriceMinor != 0 || l.QuotedTotalMinor != 0 || l.TaxAllocatedMinor != 0 {
		t.Fatalf("line amounts left visible: %+v", l)
	}
	if l.Quantity != 2 {
		t.Fatalf("what to prepare must stay: %+v", l)
	}
}

func TestPrepareOnlyStepsExcludeMoneyAndHandover(t *testing.T) {
	for _, allowed := range []Transition{TransitionPreparing, TransitionReady, TransitionPicking, TransitionPack, TransitionReadyForPickup} {
		if !prepareTransitions[allowed] {
			t.Fatalf("%s should be allowed for preparing staff", allowed)
		}
	}
	for _, refused := range []Transition{TransitionAccept, TransitionReject, TransitionCancel, TransitionHandover, TransitionComplete, TransitionDelivered, TransitionDeliver, TransitionPickup, TransitionDelivering} {
		if prepareTransitions[refused] {
			t.Fatalf("%s must need full order access", refused)
		}
	}
}
