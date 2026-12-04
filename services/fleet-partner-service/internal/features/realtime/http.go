package realtime

import (
	"net/http"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/accesscontrol"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
)

// PermissionToken is the permission a staff member needs for a realtime
// token: any member who can read the organization can watch its board.
const PermissionToken = "organization.read"

// Handler issues realtime tokens to organization staff.
type Handler struct {
	notifier *Notifier
	enabled  bool
	a        *accesscontrol.Authorizer
}

// NewHandler builds the handler. Disabled, the route answers not found.
func NewHandler(notifier *Notifier, enabled bool, a *accesscontrol.Authorizer) *Handler {
	return &Handler{notifier: notifier, enabled: enabled, a: a}
}

// RegisterTenantRoutes mounts POST /realtime/token.
func (h *Handler) RegisterTenantRoutes(g *gin.RouterGroup) {
	g.POST("/realtime/token", h.token)
}

func (h *Handler) token(c *gin.Context) {
	if !h.enabled || !h.notifier.Configured() {
		respond.Error(c, apperrors.NotFound("Realtime delivery is not enabled.", nil))
		return
	}
	t, ok := middleware.TenantFromGin(c)
	if !ok || h.a == nil || t.OrganizationUserID == "" {
		respond.Error(c, apperrors.Forbidden("Organization scope is required.", nil))
		return
	}
	rv := int64(1)
	if x, ok := c.Get(middleware.TenantRoleVersionKey); ok {
		rv, _ = x.(int64)
	}
	if err := h.a.Require(c, t.OrganizationID, t.OrganizationUserID, rv, PermissionToken, accesscontrol.Target{}); err != nil {
		respond.Error(c, err)
		return
	}
	token, expiresIn, err := h.notifier.Token(c.Request.Context(), t.OrganizationUserID)
	if err != nil {
		respond.Error(c, apperrors.Unavailable("Realtime delivery is unavailable.", err))
		return
	}
	respond.JSON(c, http.StatusOK, gin.H{"token": token, "expiresIn": expiresIn, "websocketPath": WebSocketPath,
		"audienceKey": AudienceKey(t.OrganizationID), "recipientType": RecipientType})
}
