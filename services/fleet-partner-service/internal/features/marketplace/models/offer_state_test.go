package models

import "testing"

// TestOfferTransitionMatrix pins the Section 58.3 offer moves.
func TestOfferTransitionMatrix(t *testing.T) {
	statuses := []string{OfferOffered, OfferReserved, OfferAccepted, OfferDeclined, OfferExpired, OfferCancelled}
	allowed := map[[2]string]bool{
		{OfferOffered, OfferReserved}: true, {OfferOffered, OfferAccepted}: true, {OfferReserved, OfferAccepted}: true,
		{OfferReserved, OfferOffered}: true,
		{OfferOffered, OfferDeclined}: true, {OfferReserved, OfferDeclined}: true,
		{OfferOffered, OfferExpired}: true, {OfferReserved, OfferExpired}: true,
		{OfferOffered, OfferCancelled}: true, {OfferReserved, OfferCancelled}: true, {OfferAccepted, OfferCancelled}: true,
	}
	for _, from := range statuses {
		for _, to := range statuses {
			if got := CanTransitionOffer(from, to); got != allowed[[2]string{from, to}] {
				t.Errorf("%s -> %s = %v", from, to, got)
			}
		}
	}
	if len(OfferPredecessors("UNKNOWN")) != 0 {
		t.Fatal("an unknown target has no predecessors")
	}
}
