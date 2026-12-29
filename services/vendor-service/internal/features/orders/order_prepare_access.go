package orders

import (
	"context"
	"errors"
)

// PermOrdersPrepare is the kitchen's and the stock room's view of orders:
// what to cook or pick, and moving an order through preparing, ready,
// picking and packed. It never shows money, and never cancels or refunds.
const PermOrdersPrepare = "vendor.orders.prepare"

// prepareTransitions are the steps someone who only prepares may take.
var prepareTransitions = map[Transition]bool{
	TransitionPreparing:      true,
	TransitionReady:          true,
	TransitionPicking:        true,
	TransitionPack:           true,
	TransitionReadyForPickup: true,
}

// authorizeOrRead resolves full order access first and falls back to the
// prepare-only view. prepareOnly tells the caller to hide money.
func (s *Service) authorizeOrRead(ctx context.Context, actor Actor, full string) (scope Scope, prepareOnly bool, err error) {
	scope, err = s.authorize(ctx, actor, full)
	if err == nil {
		return scope, false, nil
	}
	if !errors.Is(err, ErrForbidden) {
		return Scope{}, false, err
	}
	scope, prepErr := s.authorize(ctx, actor, PermOrdersPrepare)
	if prepErr != nil {
		return Scope{}, false, err
	}
	return scope, true, nil
}

// prepareView blanks every amount on an order for someone who only
// prepares it: they see items, quantities, notes and status, never money.
func prepareView(o *VendorOrder) {
	o.PricesHidden = true
	o.ProductSubtotalMinor, o.MaxProductSubtotalMinor = 0, 0
	o.ProductVendorFundedMinor, o.ProductPlatformFundedMinor, o.ProductOtherFundedMinor = 0, 0, 0
	o.OrderVendorFundedMinor, o.OrderPlatformFundedMinor, o.OrderOtherFundedMinor = 0, 0, 0
	o.DeliveryGrossMinor, o.DeliveryCustomerMinor = 0, 0
	o.DeliveryVendorFundedMinor, o.DeliveryPlatformFundedMinor, o.DeliveryOtherFundedMinor = 0, 0, 0
	o.CustomerPayableMinor, o.VendorPayableMinor = 0, 0
	o.RefundAllocatedMinor, o.SettlementAllocatedMinor, o.RefundRefundedMinor = 0, 0, 0
	o.PromotionSnapshot, o.DeliveryFundingSnapshot = nil, nil
	o.Allocations = nil
	for i := range o.Lines {
		l := &o.Lines[i]
		l.UnitPriceMinor, l.QuotedTotalMinor, l.MaxAuthorizedTotalMinor = 0, 0, 0
		l.DiscountAllocatedMinor, l.FeeAllocatedMinor, l.TaxAllocatedMinor = 0, 0, 0
	}
}

// prepareMeasurement blanks the money on a weighed line for a picker.
func prepareMeasurement(m *VariableMeasurement) {
	if m == nil {
		return
	}
	m.UnitPriceMinor, m.EstimatedAmountMinor, m.FinalAmountMinor = 0, 0, 0
}
