package http

import (
	"context"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/concurrency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
)

// SelfAvailabilityUseCases is the slice of the providers service the
// provider self-availability routes call (Section 58.2, X1). Both wrap the
// same membership transition the company /unavailable and /available
// routes use.
type SelfAvailabilityUseCases interface {
	ProviderMarkUnavailable(ctx context.Context, organizationID, membershipID, providerID, correlationID, reason string, until *time.Time, expectedVersion int64) error
	ProviderMarkAvailable(ctx context.Context, organizationID, membershipID, providerID, correlationID string, expectedVersion int64) error
}

// SelfAvailabilityRoutes are the provider self-service availability routes,
// mounted under /internal/fleet-partner/v1 next to the provider's own
// sub-wallet and schedule routes.
func SelfAvailabilityRoutes() []Route {
	return []Route{
		{Method: "POST", Path: "/providers/:providerId/unavailable", OperationID: "markProviderOwnUnavailable"},
		{Method: "POST", Path: "/providers/:providerId/available", OperationID: "markProviderOwnAvailable"},
	}
}

// SelfAvailabilityHandler serves the provider self-availability routes. The
// membership is resolved by the SelfResolver from the verified caller and
// :providerId, never from the request body.
type SelfAvailabilityHandler struct {
	service  SelfAvailabilityUseCases
	resolver *SelfResolver
}

// NewSelfAvailabilityHandler builds the handler.
func NewSelfAvailabilityHandler(service SelfAvailabilityUseCases, resolver *SelfResolver) *SelfAvailabilityHandler {
	return &SelfAvailabilityHandler{service: service, resolver: resolver}
}

// RegisterSelfAvailabilityRoutes mounts the routes. Without a resolver there
// is no trustworthy way to know whose membership is being changed, so
// nothing is mounted.
func RegisterSelfAvailabilityRoutes(group *gin.RouterGroup, h *SelfAvailabilityHandler) {
	if h == nil || h.resolver == nil || h.service == nil {
		return
	}
	for _, route := range SelfAvailabilityRoutes() {
		operation := route.OperationID
		group.Handle(route.Method, route.Path, func(c *gin.Context) { h.handle(c, operation) })
	}
}

type selfUnavailableRequest struct {
	Reason string     `json:"reason"`
	Until  *time.Time `json:"until"`
}

func (h *SelfAvailabilityHandler) handle(c *gin.Context, operation string) {
	organizationID, membershipID, ok := h.resolver.ResolveMembership(c)
	if !ok {
		return
	}
	// If-Match is optional here: the provider's app does not hold the
	// membership version; without it the current version is used and the
	// transition is still checked under the row's from-status guard.
	var expected int64
	if raw := c.GetHeader("If-Match"); raw != "" {
		v, err := concurrency.ParseIfMatch(raw)
		if err != nil {
			respond.Error(c, err)
			return
		}
		expected = v
	}
	providerID := c.Param("providerId")
	correlation := middleware.GetCorrelationID(c)
	switch operation {
	case "markProviderOwnUnavailable":
		var request selfUnavailableRequest
		if err := c.ShouldBindJSON(&request); err != nil {
			respond.Error(c, apperrors.BadRequest("Request body must be valid JSON.", nil))
			return
		}
		if err := h.service.ProviderMarkUnavailable(c.Request.Context(), organizationID, membershipID, providerID, correlation, request.Reason, request.Until, expected); err != nil {
			respond.Error(c, err)
			return
		}
		respond.OK(c, gin.H{"membershipId": membershipID, "status": models.StatusTemporarilyUnavailable})
	case "markProviderOwnAvailable":
		if err := h.service.ProviderMarkAvailable(c.Request.Context(), organizationID, membershipID, providerID, correlation, expected); err != nil {
			respond.Error(c, err)
			return
		}
		respond.OK(c, gin.H{"membershipId": membershipID, "status": models.StatusActive})
	default:
		respond.Error(c, apperrors.NotFound("Resource not found.", nil))
	}
}
