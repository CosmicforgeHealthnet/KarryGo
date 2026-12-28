package bookingusecases

import (
	"context"
	"strings"

	bookingmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/booking/models"
	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/apperrors"
)

// AdminCanceller executes an HQ-approved cancellation request (recorded by
// the admin CANCEL_BOOKING command) through CancelByCustomer itself: the same
// guarded transition, provider release, outbox event, driver notification
// and refund of held escrow through payment-wallet's refund process. It
// never writes a booking state or moves money on its own.
//
// Only an independent ride is cancelled here; a request whose booking has
// since ended or started is REFUSED, any other failure is retried.
func (s *BookingService) AdminCanceller() admincancel.Canceller {
	return func(ctx context.Context, c admincancel.Claimed) (admincancel.Outcome, error) {
		booking, err := s.bookings.GetByID(ctx, c.BookingID)
		if err != nil {
			if appErr := apperrors.From(err); appErr != nil && appErr.Status == 404 {
				return admincancel.Refused("NOT_FOUND"), nil
			}
			return admincancel.Outcome{}, err
		}
		if booking.IsCorporateManaged || booking.OrganizationID != nil {
			return admincancel.Refused("NOT_INDEPENDENT"), nil
		}
		if outcome, final := adminTerminal(booking.Status); final {
			return outcome, nil
		}
		reason := "admin_cancelled:" + strings.ToLower(c.ReasonCode)
		if _, err := s.CancelByCustomer(ctx, c.BookingID, booking.CustomerID, reason); err != nil {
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

func adminTerminal(status bookingmodels.Status) (admincancel.Outcome, bool) {
	switch status {
	case bookingmodels.StatusCancelled, bookingmodels.StatusUnmatched, bookingmodels.StatusCompleted:
		return admincancel.Refused("ALREADY_ENDED"), true
	case bookingmodels.StatusInProgress, bookingmodels.StatusPickupVerificationPending:
		return admincancel.Refused("IN_TRANSIT"), true
	}
	return admincancel.Outcome{}, false
}
