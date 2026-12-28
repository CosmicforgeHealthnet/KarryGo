package bookinghttp

import (
	"context"
	nethttp "net/http"

	"github.com/gin-gonic/gin"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
	providerauthmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/models"
	providerprofilemodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_profile/models"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
)

// customerBookingReader loads a booking only when it belongs to the customer;
// any other booking is reported as not found.
type customerBookingReader interface {
	GetBooking(ctx context.Context, id, customerID string) (bookingmodels.PublicBooking, error)
}

type providerReader interface {
	GetByID(ctx context.Context, id string) (providerauthmodels.Provider, error)
}

type truckReader interface {
	GetByIDAnywhere(ctx context.Context, id string) (providerprofilemodels.Truck, error)
}

// phoneVisibleStatuses are the states in which the customer may call the
// driver: the trip is live. Before acceptance and after it ends the number is
// withheld.
var phoneVisibleStatuses = map[string]bool{
	bookingmodels.StatusAccepted:        true,
	bookingmodels.StatusEnRoutePickup:   true,
	bookingmodels.StatusArrivedAtPickup: true,
	bookingmodels.StatusPickedUp:        true,
	bookingmodels.StatusEnRouteDelivery: true,
	bookingmodels.StatusDelivered:       true,
}

// GetBookingProvider returns the driver assigned to the caller's own booking.
func (h *BookingHandler) GetBookingProvider(c *gin.Context) {
	booking, ok := h.ownedBooking(c)
	if !ok {
		return
	}
	if booking.ProviderID == nil || *booking.ProviderID == "" || h.providerRepo == nil {
		httpx.Abort(c, apperrors.NotFound("No driver is assigned to this booking.", nil))
		return
	}
	provider, err := h.providerRepo.GetByID(c.Request.Context(), *booking.ProviderID)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	phone := ""
	// With in-app chat and calls on, the customer never receives the
	// driver's number.
	if phoneVisibleStatuses[booking.Status] && !h.hideDriverPhone {
		phone = provider.Phone
	}
	c.JSON(nethttp.StatusOK, gin.H{"success": true, "data": gin.H{
		"id":                provider.ID,
		"first_name":        provider.FirstName,
		"last_name":         provider.LastName,
		"profile_photo_url": provider.ProfilePhotoURL,
		"phone":             phone,
		"rating":            provider.Rating,
		"total_trips":       provider.TotalTrips,
		"created_at":        provider.CreatedAt,
	}})
}

// GetBookingTruck returns the truck assigned to the caller's own booking.
func (h *BookingHandler) GetBookingTruck(c *gin.Context) {
	booking, ok := h.ownedBooking(c)
	if !ok {
		return
	}
	if booking.TruckID == nil || *booking.TruckID == "" || h.truckRepo == nil {
		httpx.Abort(c, apperrors.NotFound("No truck is assigned to this booking.", nil))
		return
	}
	truck, err := h.truckRepo.GetByIDAnywhere(c.Request.Context(), *booking.TruckID)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	c.JSON(nethttp.StatusOK, gin.H{"success": true, "data": gin.H{
		"id":           truck.ID,
		"make":         truck.Make,
		"model":        truck.Model,
		"color":        truck.Color,
		"plate_number": truck.PlateNumber,
		"truck_type":   truck.TruckType,
	}})
}

func (h *BookingHandler) ownedBooking(c *gin.Context) (bookingmodels.PublicBooking, bool) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return bookingmodels.PublicBooking{}, false
	}
	booking, err := h.bookings.GetBooking(c.Request.Context(), c.Param("id"), claims.Subject)
	if err != nil {
		httpx.Abort(c, err)
		return bookingmodels.PublicBooking{}, false
	}
	return booking, true
}
