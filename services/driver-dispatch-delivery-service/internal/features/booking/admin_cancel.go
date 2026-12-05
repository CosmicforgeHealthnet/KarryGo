package booking

import (
	"context"
	"errors"
	"strings"

	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/apperrors"
)

// AdminCanceller executes an HQ-approved cancellation request through the
// customer cancel path itself: the same trip cancel, broadcast cancel, rider
// notification and wallet refund of held escrow (payment-wallet's refund
// process, keyed exactly as a customer cancel). Nothing here writes a
// booking state or moves money on its own.
//
// A request that the cancel path refuses for a state that will not change
// (already ended, already in transit) is REFUSED; anything else (a rider
// just being assigned, a dependency outage) is retried.
func (s *Service) AdminCanceller() admincancel.Canceller {
	return func(ctx context.Context, c admincancel.Claimed) (admincancel.Outcome, error) {
		state, ok, err := s.repository.GetWithDerivedState(ctx, c.BookingID)
		if err != nil {
			return admincancel.Outcome{}, err
		}
		if !ok {
			return admincancel.Refused("NOT_FOUND"), nil
		}
		if outcome, final := adminTerminal(state.WireStatus()); final {
			return outcome, nil
		}
		reason := "admin_cancelled:" + strings.ToLower(c.ReasonCode)
		if _, err := s.CancelBooking(ctx, state.Booking.CustomerID, c.BookingID, reason); err != nil {
			refreshed, ok, readErr := s.repository.GetWithDerivedState(ctx, c.BookingID)
			if readErr == nil && ok {
				if refreshed.WireStatus() == WireCancelled {
					return admincancel.Cancelled("CANCELLED_BY_ADMIN"), nil
				}
				if outcome, final := adminTerminal(refreshed.WireStatus()); final {
					return outcome, nil
				}
			}
			var appErr *apperrors.Error
			if errors.As(err, &appErr) && appErr.Status == 409 && strings.Contains(appErr.Message, "original delivery") {
				return admincancel.Refused("RETURN_EXECUTION"), nil
			}
			return admincancel.Outcome{}, err
		}
		return admincancel.Cancelled("CANCELLED_BY_ADMIN"), nil
	}
}

func adminTerminal(status string) (admincancel.Outcome, bool) {
	switch status {
	case WireCancelled, WireUnmatched, WireCompleted:
		return admincancel.Refused("ALREADY_ENDED"), true
	case WireInTransit, WireDelivered:
		return admincancel.Refused("IN_TRANSIT"), true
	}
	return admincancel.Outcome{}, false
}
