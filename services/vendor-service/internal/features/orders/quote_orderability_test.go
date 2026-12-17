package orders

import (
	"errors"
	"testing"
)

func TestQuoteNotOrderableFailureKeepsPublicErrorAndCarriesReason(t *testing.T) {
	err := NewQuoteNotOrderableFailure("checkout_revision_changed")
	if !errors.Is(err, ErrQuoteNotOrderable) {
		t.Fatal("reasoned failure no longer matches ErrQuoteNotOrderable")
	}
	if got := err.Error(); got != ErrQuoteNotOrderable.Error() {
		t.Fatalf("public error text changed: got %q", got)
	}
	if got := QuoteNotOrderableReason(err); got != "checkout_revision_changed" {
		t.Fatalf("reason=%q", got)
	}
	if got := QuoteNotOrderableReason(ErrQuoteNotOrderable); got != "unclassified" {
		t.Fatalf("unclassified reason=%q", got)
	}
}
