package bookinghttp

import (
	"github.com/gin-gonic/gin"
	"github.com/redis/go-redis/v9"

	bookingusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/usecases"
	providerauthrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/repositories"
	providerauthusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/usecases"
	providerprofilerepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_profile/repositories"
	sharedauth "cosmicforge/logistics/shared/go/auth"
)

func RegisterBookingRoutes(
	group *gin.RouterGroup,
	svc *bookingusecases.BookingService,
	authSvc *providerauthusecases.AuthService,
	customerSigner *sharedauth.TokenSigner,
	trackTokenSecret []byte,
	providerRepo providerauthrepositories.ProviderRepository,
	truckRepo providerprofilerepositories.TruckRepository,
	redisClient *redis.Client,
) {
	handler := NewBookingHandler(svc, providerRepo, truckRepo)
	handler.hideDriverPhone = InAppContact

	// Public fare estimation (no auth)
	group.POST("/customer/bookings/estimate", handler.EstimateFare)

	// Customer routes (bearer auth: role=customer, service=customer)
	customerGroup := group.Group("/customer")
	customerGroup.Use(sharedauth.BearerMiddleware(customerSigner, "customer", "customer"))
	customerGroup.POST("/bookings", handler.CreateBooking)
	customerGroup.GET("/bookings", handler.ListCustomerBookings)
	customerGroup.GET("/bookings/:id", handler.GetCustomerBooking)
	customerGroup.GET("/bookings/:id/waiting", handler.CustomerWaiting)
	customerGroup.GET("/bookings/:id/location", handler.GetBookingLocation)
	customerGroup.POST("/bookings/:id/card-payment", handler.InitiateCardPayment)
	customerGroup.PUT("/bookings/:id/cancel", handler.CancelBooking)
	customerGroup.POST("/bookings/:id/review", handler.SubmitReview)
	customerGroup.GET("/bookings/:id/review", handler.GetCustomerBookingReview)
	customerGroup.POST("/bookings/:id/verify-driver", handler.VerifyDriverAtPickup)
	customerGroup.GET("/bookings/:id/verification-code", handler.GetVerificationCode)
	RegisterReceiverCredentialRoute(customerGroup, handler)
	customerGroup.POST("/bookings/:id/verification-code/resend", handler.ResendVerificationCode)
	customerGroup.GET("/bookings/:id/provider", handler.GetBookingProvider)
	customerGroup.GET("/bookings/:id/truck", handler.GetBookingTruck)

	// Live-track websocket. The socket sits outside the bearer group because a
	// websocket handshake cannot carry an Authorization header; it accepts only
	// the short-lived booking-scoped token minted by the bearer route, so the
	// long-lived access token never travels in a URL.
	if redisClient != nil {
		track := NewTrackHandler(svc, NewTrackTokens(trackTokenSecret, TrackTokenTTL), redisClient)
		customerGroup.POST("/bookings/:id/track-token", track.IssueTrackToken)
		group.GET("/customer/bookings/:id/track", track.StreamBookingTrack)
	}

	// Provider routes (bearer auth: role=truck_provider, service=hauling)
	providerGroup := group.Group("/provider")
	providerGroup.Use(sharedauth.BearerMiddleware(authSvc.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService))
	providerGroup.GET("/earnings", handler.GetProviderEarnings)
	providerGroup.GET("/bookings", handler.ListProviderBookings)
	providerGroup.GET("/bookings/:id", handler.GetProviderBooking)
	providerGroup.GET("/bookings/:id/review", handler.GetProviderBookingReview)
	providerGroup.PUT("/bookings/:id/accept", handler.AcceptBooking)
	providerGroup.PUT("/bookings/:id/reject", handler.RejectBooking)
	providerGroup.PUT("/bookings/:id/en-route-pickup", handler.MarkEnRoutePickup)
	providerGroup.PUT("/bookings/:id/arrived", handler.MarkArrivedAtPickup)
	providerGroup.GET("/bookings/:id/pickup-credential", handler.GetPickupCredential)
	providerGroup.POST("/bookings/:id/pickup-credential/resend", handler.ResendPickupCredential)
	providerGroup.PUT("/bookings/:id/pickup-confirmed", handler.ConfirmPickup)
	providerGroup.PUT("/bookings/:id/en-route-delivery", handler.MarkEnRouteDelivery)
	providerGroup.PUT("/bookings/:id/arrived-dropoff", handler.MarkArrivedAtDropoff)
	providerGroup.GET("/bookings/:id/waiting", handler.ProviderWaiting)
	providerGroup.PUT("/bookings/:id/delivered", handler.ConfirmDelivery)
	providerGroup.PUT("/bookings/:id/cancel", handler.CancelByProvider)
}

func RegisterReceiverCredentialRoute(customerGroup *gin.RouterGroup, handler *BookingHandler) {
	customerGroup.GET("/receivers/bookings/:id/credentials/:challengeRef", handler.ReadReceiverCredential)
}
