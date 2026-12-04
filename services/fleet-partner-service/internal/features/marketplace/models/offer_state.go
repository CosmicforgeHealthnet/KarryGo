package models

import "time"

// offerPredecessors is the Section 58.3 offer state machine, keyed by the
// target status:
//
//	OFFERED -> RESERVED (source reservation pending confirmation)
//	OFFERED | RESERVED -> ACCEPTED (source confirmed)
//	RESERVED -> OFFERED (source refused or released the reservation)
//	OFFERED | RESERVED -> DECLINED | EXPIRED
//	OFFERED | RESERVED | ACCEPTED -> CANCELLED (source cancelled the request)
var offerPredecessors = map[string][]string{
	OfferReserved:  {OfferOffered},
	OfferAccepted:  {OfferOffered, OfferReserved},
	OfferOffered:   {OfferReserved},
	OfferDeclined:  {OfferOffered, OfferReserved},
	OfferExpired:   {OfferOffered, OfferReserved},
	OfferCancelled: {OfferOffered, OfferReserved, OfferAccepted},
}

// OfferPredecessors returns the statuses an offer may move to target from.
// The repository's SetStatus refuses any other from-state.
func OfferPredecessors(target string) []string {
	out := offerPredecessors[target]
	if out == nil {
		return []string{}
	}
	return out
}

// CanTransitionOffer reports whether an offer may move from -> to.
func CanTransitionOffer(from, to string) bool {
	for _, allowed := range offerPredecessors[to] {
		if allowed == from {
			return true
		}
	}
	return false
}

// ReservedOfferGrace is how long past its deadline a RESERVED offer waits
// for the source to confirm or release the reservation before the expiry
// worker expires it (Section 58.3: reserved offers must expire).
const ReservedOfferGrace = 15 * time.Minute
