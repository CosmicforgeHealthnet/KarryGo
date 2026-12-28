package commercequote

import (
	"context"
	"errors"
	"testing"
	"time"

	"cosmicforge/logistics/shared/go/commercequote"
	"cosmicforge/logistics/shared/go/dispatchcommerce"
	"cosmicforge/logistics/shared/go/dispatchpricing"
)

type approvedReaderFake struct {
	records map[string]ApprovedQuoteRecord
	err     error
	calls   int
}

func (f *approvedReaderFake) FindApprovedQuote(_ context.Context, caller, quoteID string) (ApprovedQuoteRecord, bool, error) {
	f.calls++
	if f.err != nil {
		return ApprovedQuoteRecord{}, false, f.err
	}
	record, ok := f.records[caller+":"+quoteID]
	return record, ok, nil
}

func approvedFixture(now time.Time) (dispatchcommerce.ApprovedQuote, *approvedReaderFake) {
	binding := dispatchcommerce.ApprovedQuote{QuoteID: "dq_checkout", QuoteReference: "vfq_checkout", QuoteRevision: 2, FeeMinor: 124250, Currency: "NGN"}
	reader := &approvedReaderFake{records: map[string]ApprovedQuoteRecord{
		dispatchcommerce.SignatureCaller + ":dq_checkout": {
			ID: "dq_checkout", QuoteReference: "vfq_checkout", Revision: 2, Serviceable: true,
			FeeMinor: 124250, Currency: "NGN", ExpiresAt: now.Add(10 * time.Minute),
		},
	}}
	return binding, reader
}

// The route quote a paid mission is created against must carry the fee the
// customer approved, not a second price computed from road distance.
func TestMultiStopQuoteHonoursTheApprovedCheckoutFee(t *testing.T) {
	now := time.Now().UTC()
	binding, reader := approvedFixture(now)
	request := validMultiStopQuote(now)
	request.ApprovedQuote = &binding
	service := NewMultiStop(MultiStopOptions{Store: &multiStopStoreFake{}, Approved: reader, Routes: &routePlannerFake{}, Live: availabilityFake{count: 1}, Now: func() time.Time { return now }})
	quote, err := service.Quote(context.Background(), dispatchcommerce.SignatureCaller, request)
	if err != nil {
		t.Fatal(err)
	}
	if !quote.Serviceable || quote.FeeMinor != binding.FeeMinor || quote.Currency != "NGN" {
		t.Fatalf("approved fee not honoured: %+v", quote)
	}
	if recomputed := dispatchpricing.FareKobo(12.345, multiStopPackageSize(request.Parcels), dispatchpricing.TierStandard); recomputed == binding.FeeMinor {
		t.Fatal("fixture must make the route price differ from the approved fee")
	}
	if quote.DistanceMeters != 12_345 || len(quote.StopSequence) != 3 {
		t.Fatalf("route evidence must still be planned: %+v", quote)
	}
}

func TestMultiStopQuoteRefusesAnApprovedQuoteItCannotHonour(t *testing.T) {
	now := time.Now().UTC()
	for name, tc := range map[string]struct {
		mutate func(*dispatchcommerce.ApprovedQuote, *ApprovedQuoteRecord)
		reason string
	}{
		"unknown":             {func(b *dispatchcommerce.ApprovedQuote, _ *ApprovedQuoteRecord) { b.QuoteID = "dq_other" }, ReasonApprovedQuoteUnknown},
		"superseded revision": {func(b *dispatchcommerce.ApprovedQuote, _ *ApprovedQuoteRecord) { b.QuoteRevision = 1 }, ReasonApprovedQuoteMismatch},
		"different fee":       {func(b *dispatchcommerce.ApprovedQuote, _ *ApprovedQuoteRecord) { b.FeeMinor = 1 }, ReasonApprovedQuoteMismatch},
		"expired": {func(_ *dispatchcommerce.ApprovedQuote, r *ApprovedQuoteRecord) {
			r.ExpiresAt = now.Add(-time.Second)
		}, ReasonApprovedQuoteExpired},
		"refusal": {func(_ *dispatchcommerce.ApprovedQuote, r *ApprovedQuoteRecord) { r.Serviceable = false }, ReasonApprovedQuoteNotServiceable},
	} {
		t.Run(name, func(t *testing.T) {
			binding, reader := approvedFixture(now)
			key := dispatchcommerce.SignatureCaller + ":dq_checkout"
			stored := reader.records[key]
			tc.mutate(&binding, &stored)
			reader.records[key] = stored
			request := validMultiStopQuote(now)
			request.ApprovedQuote = &binding
			routes := &routePlannerFake{}
			service := NewMultiStop(MultiStopOptions{Store: &multiStopStoreFake{}, Approved: reader, Routes: routes, Now: func() time.Time { return now }})
			quote, err := service.Quote(context.Background(), dispatchcommerce.SignatureCaller, request)
			if err != nil {
				t.Fatal(err)
			}
			if quote.Serviceable || quote.FeeMinor != 0 || quote.ReasonCode != tc.reason {
				t.Fatalf("got %+v, want refusal %s", quote, tc.reason)
			}
			if len(routes.points) != 0 {
				t.Fatal("a refused binding must not be re-priced on a route")
			}
		})
	}
}

func TestMultiStopQuoteFailsClosedWhenTheApprovedQuoteCannotBeRead(t *testing.T) {
	now := time.Now().UTC()
	binding, _ := approvedFixture(now)
	request := validMultiStopQuote(now)
	request.ApprovedQuote = &binding
	for name, reader := range map[string]ApprovedQuoteReader{"unwired": nil, "read fault": &approvedReaderFake{err: errors.New("db down")}} {
		t.Run(name, func(t *testing.T) {
			service := NewMultiStop(MultiStopOptions{Store: &multiStopStoreFake{}, Approved: reader, Routes: &routePlannerFake{}, Now: func() time.Time { return now }})
			if _, err := service.Quote(context.Background(), dispatchcommerce.SignatureCaller, request); !errors.Is(err, ErrUnavailable) {
				t.Fatalf("err=%v, want ErrUnavailable (retryable, never a refusal)", err)
			}
		})
	}
}

// Checkout and the mission route quote use one express rule: evidenced
// urgency (hot food), never the customer's FASTEST/BALANCED/SAVER mode.
func TestCommerceExpressRuleIsSharedByCheckoutAndRouteQuotes(t *testing.T) {
	now := time.Now().UTC()
	price := func(mode dispatchcommerce.Mode, hot bool) int64 {
		request := validMultiStopQuote(now)
		request.Mode = mode
		request.Parcels[0].Handling.Hot = hot
		service := NewMultiStop(MultiStopOptions{Store: &multiStopStoreFake{}, Routes: &routePlannerFake{}, Now: func() time.Time { return now }})
		quote, err := service.Quote(context.Background(), dispatchcommerce.SignatureCaller, request)
		if err != nil {
			t.Fatal(err)
		}
		return quote.FeeMinor
	}
	if price(dispatchcommerce.ModeFastest, false) != price(dispatchcommerce.ModeBalanced, false) {
		t.Fatal("FASTEST must not add an express surcharge the checkout quote never charged")
	}
	if price(dispatchcommerce.ModeBalanced, true) <= price(dispatchcommerce.ModeBalanced, false) {
		t.Fatal("hot food must be priced express on the route quote, as it is at checkout")
	}
	if tierFor(commercequote.UrgencyImmediate) != commerceTier(true) || tierFor(commercequote.UrgencyStandard) != commerceTier(false) {
		t.Fatal("checkout tier diverged from the shared commerce rule")
	}
}
