package booking

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/apiresponse"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

// Restaurant and shop deliveries are Dispatch bookings created by the
// commerce path. The customer's order only knows the mission reference, so
// this resolves it to the booking the customer owns; the ordinary booking
// routes then give the delivery code, the rider's location and live tracking.

type commerceBookingResolver interface {
	CommerceBookingFor(ctx context.Context, customerID, missionRef string) (string, error)
}

// CommerceBookingFor returns the booking behind a commerce mission, only for
// the customer who owns it. The mission is matched by any of its references,
// including the plan slot the customer's order carries.
func (r *PostgresRepository) CommerceBookingFor(ctx context.Context, customerID, missionRef string) (string, error) {
	var bookingID string
	err := r.db.QueryRow(ctx, `SELECT booking_id::text FROM commerce_missions
		WHERE (canonical_ref=$2 OR mission_ref=$2 OR mission_slot_ref=$2) AND customer_id::text=$1
		ORDER BY created_at DESC LIMIT 1`, customerID, missionRef).Scan(&bookingID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", apperrors.NotFound("Delivery was not found.", nil)
	}
	return bookingID, err
}

// CommerceBooking resolves a commerce delivery to the customer's booking.
func (s *Service) CommerceBooking(ctx context.Context, customerID, missionRef string) (map[string]string, error) {
	missionRef = strings.TrimSpace(missionRef)
	resolver, ok := s.repository.(commerceBookingResolver)
	if !ok || missionRef == "" || len(missionRef) > 200 {
		return nil, apperrors.NotFound("Delivery was not found.", nil)
	}
	bookingID, err := resolver.CommerceBookingFor(ctx, customerID, missionRef)
	if err != nil {
		return nil, err
	}
	return map[string]string{"booking_id": bookingID}, nil
}

// GetCommerceBooking serves GET /commerce-missions/:missionRef/booking.
func (h *Handler) GetCommerceBooking(c *gin.Context) {
	customer, ok := customerID(c)
	if !ok {
		return
	}
	result, err := h.service.CommerceBooking(c.Request.Context(), customer, c.Param("missionRef"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	c.Header("Cache-Control", "no-store")
	apiresponse.RespondSuccess(c, http.StatusOK, "Delivery booking found.", result)
}
