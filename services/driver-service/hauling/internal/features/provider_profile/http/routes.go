package providerprofilehttp

import (
	"github.com/gin-gonic/gin"

	providerauthusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/usecases"
	providerprofileusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_profile/usecases"
	sharedauth "cosmicforge/logistics/shared/go/auth"
)

func RegisterProfileRoutes(group *gin.RouterGroup, svc *providerprofileusecases.ProfileService, authSvc *providerauthusecases.AuthService) {
	handler := NewProfileHandler(svc)

	protected := group.Group("/provider")
	protected.Use(sharedauth.BearerMiddleware(authSvc.AccessSigner(), providerauthusecases.ProviderRole, providerauthusecases.ProviderService))

	protected.GET("/profile", handler.GetProfile)
	protected.PUT("/profile", handler.UpdateProfile)
	protected.GET("/contact-availability", handler.CheckContactAvailability)

	protected.POST("/trucks", handler.CreateTruck)
	protected.GET("/trucks", handler.ListTrucks)
	protected.GET("/trucks/:id", handler.GetTruck)
	protected.PUT("/trucks/:id", handler.UpdateTruck)
}
