package dispatchcommerce

import "testing"

// An approved-quote binding is optional, but when it is present it must name
// one exact issued quote and the fee the customer paid. A half-filled binding
// would let a caller ask the authority to "honour" a fee it never stated.
func TestApprovedQuoteBindingMustBeComplete(t *testing.T) {
	var absent *ApprovedQuote
	if !absent.valid() {
		t.Fatal("an absent binding is valid: the route quote is priced by the authority")
	}
	complete := ApprovedQuote{QuoteID: "dq_1", QuoteReference: "vfq_1", QuoteRevision: 1, FeeMinor: 124250, Currency: "NGN"}
	if !complete.valid() {
		t.Fatal("complete binding refused")
	}
	for name, mutate := range map[string]func(*ApprovedQuote){
		"no id":        func(a *ApprovedQuote) { a.QuoteID = " " },
		"no reference": func(a *ApprovedQuote) { a.QuoteReference = "" },
		"no revision":  func(a *ApprovedQuote) { a.QuoteRevision = 0 },
		"zero fee":     func(a *ApprovedQuote) { a.FeeMinor = 0 },
		"bad currency": func(a *ApprovedQuote) { a.Currency = "NAIRA" },
	} {
		candidate := complete
		mutate(&candidate)
		if candidate.valid() {
			t.Fatalf("%s: incomplete binding accepted", name)
		}
	}
}
