package bookingusecases

import (
	"context"
	"strings"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
	"cosmicforge/logistics/shared/go/admincancel"
)

// AdminCanceller executes an HQ-approved cancellation request (recorded by
// the admin CANCEL_BOOKING command) through CancelBooking itself: the same
// guarded transition, match cancel, lock release, provider notification and
// refund of held escrow through payment-wallet's refund process. It never
// writes a booking state or moves money on its own.
//
// A request whose booking has since ended or been picked up is REFUSED; any
// other failure is retried.
func (s *BookingService) AdminCanceller() admincancel.Canceller {
	return func(ctx context.Context, c admincancel.Claimed) (admincancel.Outcome, error) {
		booking, err := s.bookings.GetByID(ctx, c.BookingID)
		if err != nil {
			if isNotFound(err) {
				return admincancel.Refused("NOT_FOUND"), nil
			}
			return admincancel.Outcome{}, err
		}
		if outcome, final := adminTerminal(booking.Status); final {
			return outcome, nil
		}
		reason := "admin_cancelled:" + strings.ToLower(c.ReasonCode)
		if _, err := s.CancelBooking(ctx, c.BookingID, booking.CustomerID, reason); err != nil {
			if refreshed, readErr := s.bookings.GetByID(ctx, c.BookingID); readErr == nil {
				if refreshed.Status == bookingmodels.StatusCancelled && refreshed.CancelReason != nil && *refreshed.CancelReason == reason {
					return admincancel.Cancelled("CANCELLED_BY_ADMIN"), nil
				}
				if outcome, final := adminTerminal(refreshed.Status); final {
					return outcome, nil
				}
			}
			return admincancel.Outcome{}, err
		}
		return admincancel.Cancelled("CANCELLED_BY_ADMIN"), nil
	}
}

func adminTerminal(status string) (admincancel.Outcome, bool) {
	switch status {
	case bookingmodels.StatusCancelled, bookingmodels.StatusUnmatched, bookingmodels.StatusCompleted, bookingmodels.StatusDelivered:
		return admincancel.Refused("ALREADY_ENDED"), true
	case bookingmodels.StatusPickedUp, bookingmodels.StatusEnRouteDelivery:
		return admincancel.Refused("IN_TRANSIT"), true
	}
	return admincancel.Outcome{}, false
}
