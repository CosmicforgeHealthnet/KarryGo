package orders

import (
	"cosmicforge/logistics/shared/go/apperrors"
	"fmt"
	"testing"
)

func TestInsufficientFundsHTTPErrorIsActionableAndNotAnOutage(t *testing.T) {
	refusal := apperrors.From(orderHTTPError(fmt.Errorf("payment: %w", ErrInsufficientFunds)))
	if refusal.Status != 409 || refusal.Code != "insufficient_funds" || refusal.Retryable {
		t.Fatalf("incorrect refusal contract: %+v", refusal)
	}
	outage := apperrors.From(orderHTTPError(ErrPaymentAuthority))
	if outage.Status != 503 || !outage.Retryable {
		t.Fatalf("lost outage handling: %+v", outage)
	}
}
