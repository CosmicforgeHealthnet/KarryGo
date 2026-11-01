package main

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/vendor-service/internal/features/checkout"

	"cosmicforge/logistics/services/vendor-service/internal/features/checkoutquote"
	"cosmicforge/logistics/services/vendor-service/internal/features/orders"
)

// section17FChangeQuoteAuthority reuses the existing immutable Section 17D
// quote service. A requested address/service change therefore goes through the
// same checkout, inventory, logistics, pricing and promotion authorities as a
// first-time quote.
type section17FChangeQuoteAuthority struct{ quotes *checkoutquote.Service }

func (a section17FChangeQuoteAuthority) CreateReplacementQuote(ctx context.Context, customerID, sessionID, planID string) (orders.ReplacementQuote, error) {
	quote, err := a.quotes.Create(ctx, customerID, sessionID, planID)
	if err != nil {
		return orders.ReplacementQuote{}, err
	}
	return replacementQuote(quote), nil
}

func (a section17FChangeQuoteAuthority) CreateSubstitutionReplacementQuote(ctx context.Context, request orders.SubstitutionCommercialChangeRequest) (orders.ReplacementQuote, error) {
	quote, err := a.quotes.CreateSubstitutionReplacementQuote(ctx, request.CustomerID, request.CheckoutSessionID, request.FulfilmentPlanID, request.CartItemID, request.ItemRef, request.VariantRef, request.ListingRef, request.SellUnitRef, request.UnitPriceMinor)
	if err != nil {
		return orders.ReplacementQuote{}, err
	}
	return replacementQuote(quote), nil
}
func (a section17FChangeQuoteAuthority) GetReplacementQuote(ctx context.Context, customerID, quoteID string) (orders.ReplacementQuote, error) {
	quote, err := a.quotes.Get(ctx, customerID, quoteID)
	if err != nil {
		return orders.ReplacementQuote{}, err
	}
	return replacementQuote(quote), nil
}
func (a section17FChangeQuoteAuthority) ApproveReplacementQuote(ctx context.Context, customerID, quoteID, fingerprint string) (orders.ReplacementQuote, error) {
	quote, err := a.quotes.Approve(ctx, customerID, quoteID, fingerprint)
	if err != nil {
		return orders.ReplacementQuote{}, err
	}
	return replacementQuote(quote), nil
}

func replacementQuote(q checkoutquote.Quote) orders.ReplacementQuote {
	return orders.ReplacementQuote{
		CheckoutSessionID: q.CheckoutSessionID,
		ID:                q.ID, Version: q.QuoteVersion, Fingerprint: q.QuoteFingerprint,
		CustomerID: q.CustomerID,
		Address: orders.AddressSnapshot{
			SourceAddressRef: q.Address.SourceAddressRef, Title: q.Address.Title,
			Address: q.Address.Address, Latitude: q.Address.Latitude, Longitude: q.Address.Longitude,
			Description: q.Address.Description, SnapshottedAt: q.Address.SnapshottedAt,
		},
		FulfilmentPlanID: q.FulfilmentPlanID, SelectedMode: q.SelectedFulfilmentMode,
		TotalMinor: q.FinalPayableMinor, MaxAuthorizedMinor: q.MaxAuthorizedTotalMinor,
		Currency: q.Currency, ExpiresAt: q.ExpiresAt, Approved: q.State == checkoutquote.StateApproved,
	}
}

var _ orders.CommercialChangeQuoteAuthority = section17FChangeQuoteAuthority{}

// replacementCheckoutSettler closes the checkout a commercial change was quoted
// from once the change is applied. Cancelling goes through the checkout
// service, so a session that reserved stock releases only its OWN duplicate
// hold; the order keeps the reservation it was cut with, which lives on the
// order's original session and is never touched here. An order-change cart is
// then retired, so it cannot be checked out a second time.
type replacementCheckoutSettler struct {
	db       *pgxpool.Pool
	checkout *checkout.Service
}

func (a replacementCheckoutSettler) SettleReplacementCheckout(ctx context.Context, customerID, sessionID string) error {
	var ordered bool
	if err := a.db.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM commerce_parent_orders WHERE checkout_session_id=$1)`, sessionID).Scan(&ordered); err != nil || ordered {
		return err
	}
	if _, err := a.checkout.CancelSession(ctx, customerID, sessionID); err != nil && !errors.Is(err, checkout.ErrSessionNotLive) {
		return err
	}
	_, err := a.db.Exec(ctx, `UPDATE commerce_carts c SET status='CONVERTED',version=c.version+1,updated_at=now()
		  FROM commerce_checkout_sessions s
		 WHERE s.id=$1 AND s.customer_id=$2 AND c.id=s.cart_id AND c.customer_id=$2
		   AND c.purpose='ORDER_CHANGE' AND c.status IN ('ACTIVE','CHECKOUT_IN_PROGRESS')`, sessionID, customerID)
	return err
}

var _ orders.ReplacementCheckoutSettler = replacementCheckoutSettler{}
