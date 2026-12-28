package commercequote

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/dispatchcommerce"
	"cosmicforge/logistics/shared/go/dispatchpricing"
)

// Honouring the customer-approved quote.
//
// A paid commerce order already carries a delivery fee this service quoted at
// checkout and the customer approved. When Vendor later asks for the route
// quote a mission is created against, re-pricing the route would be a second
// opinion on a price that is no longer open: a road distance instead of a
// straight line, a different express rule or a parcel weight that was not yet
// measured all move the number, and a moved number used to strand the paid
// order. The route quote therefore names the approved quote, this service
// verifies that it issued exactly that quote, and the fee is the approved one.
//
// Nothing here makes the price negotiable. A binding that does not match the
// stored quote, or a quote that is no longer valid, is REFUSED with a reason
// code: the paid order then takes Vendor's existing refused-mission path
// rather than executing at a price nobody approved.

// Refusal reasons for an approved-quote binding the authority cannot honour.
const (
	ReasonApprovedQuoteUnknown        = "APPROVED_QUOTE_UNKNOWN"
	ReasonApprovedQuoteMismatch       = "APPROVED_QUOTE_MISMATCH"
	ReasonApprovedQuoteExpired        = "APPROVED_QUOTE_EXPIRED"
	ReasonApprovedQuoteNotServiceable = "APPROVED_QUOTE_NOT_SERVICEABLE"
)

// ApprovedQuoteRecord is the authority's own stored answer, read back to be
// honoured.
type ApprovedQuoteRecord struct {
	ID             string
	QuoteReference string
	Revision       int64
	Serviceable    bool
	FeeMinor       int64
	Currency       string
	ExpiresAt      time.Time
}

// ApprovedQuoteReader reads a quote this service issued to the caller.
type ApprovedQuoteReader interface {
	FindApprovedQuote(ctx context.Context, caller, quoteID string) (ApprovedQuoteRecord, bool, error)
}

// verifyApprovedQuote reports why a binding cannot be honoured, or "" when it
// names exactly the stored, still-valid quote and its fee.
func verifyApprovedQuote(binding dispatchcommerce.ApprovedQuote, stored ApprovedQuoteRecord, found bool, now time.Time) string {
	switch {
	case !found:
		return ReasonApprovedQuoteUnknown
	case strings.TrimSpace(binding.QuoteReference) != stored.QuoteReference ||
		binding.QuoteRevision != stored.Revision:
		// A different revision means the reference was re-quoted after the
		// customer approved it; the approved answer no longer exists.
		return ReasonApprovedQuoteMismatch
	case !stored.Serviceable:
		return ReasonApprovedQuoteNotServiceable
	case binding.FeeMinor != stored.FeeMinor ||
		!strings.EqualFold(strings.TrimSpace(binding.Currency), stored.Currency):
		return ReasonApprovedQuoteMismatch
	case !stored.ExpiresAt.After(now):
		return ReasonApprovedQuoteExpired
	}
	return ""
}

// commerceTier is the single express rule for commerce deliveries, shared by
// the checkout quote and the mission route quote so the two can never price
// the same delivery differently. Express is charged for evidenced urgency
// (hot food that degrades while it waits), which is what Vendor states as
// IMMEDIATE urgency at checkout and as HOT handling on the mission's parcels.
// The customer's FASTEST/BALANCED/SAVER choice changes planning, never this
// surcharge.
func commerceTier(immediate bool) string {
	if immediate {
		return dispatchpricing.TierExpress
	}
	return dispatchpricing.TierStandard
}

// parcelsAreUrgent mirrors Vendor's IMMEDIATE urgency on the mission parcels.
func parcelsAreUrgent(parcels []dispatchcommerce.Parcel) bool {
	for _, parcel := range parcels {
		if parcel.Handling.Hot {
			return true
		}
	}
	return false
}

// FindApprovedQuote reads one quote this service issued to the caller, in
// either contract version. Checkout quotes are single-stop (contract 0).
func (r *Repository) FindApprovedQuote(ctx context.Context, caller, quoteID string) (ApprovedQuoteRecord, bool, error) {
	if r == nil || r.db == nil {
		return ApprovedQuoteRecord{}, false, ErrUnavailable
	}
	var record ApprovedQuoteRecord
	err := r.db.QueryRow(ctx, `SELECT id,quote_reference,revision,serviceable,fee_minor,COALESCE(currency,''),expires_at
		  FROM commerce_delivery_quotes WHERE caller_service=$1 AND id=$2`,
		strings.TrimSpace(caller), strings.TrimSpace(quoteID)).Scan(
		&record.ID, &record.QuoteReference, &record.Revision, &record.Serviceable,
		&record.FeeMinor, &record.Currency, &record.ExpiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return ApprovedQuoteRecord{}, false, nil
	}
	if err != nil {
		return ApprovedQuoteRecord{}, false, err
	}
	return record, true, nil
}
