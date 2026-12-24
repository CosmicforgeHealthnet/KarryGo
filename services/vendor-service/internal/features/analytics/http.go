package analytics

import (
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/vendor-service/internal/platform/authctx"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

type Handler struct{ service *Service }

func NewHandler(service *Service) *Handler { return &Handler{service: service} }

// Insights: ?from=&to= in RFC 3339 (default the last 7 days) and an optional
// branch_id.
func (h *Handler) Insights(c *gin.Context) {
	value, ok := authctx.FromContext(c)
	if !ok {
		httpx.RespondError(c, apperrors.Unauthorized("Authentication is required.", nil))
		return
	}
	actor := Actor{StaffID: value.StaffID, VendorID: value.VendorID, SessionID: value.SessionID}
	to := time.Now().UTC()
	from := to.Add(-7 * 24 * time.Hour)
	var err error
	if raw := c.Query("from"); raw != "" {
		if from, err = time.Parse(time.RFC3339, raw); err != nil {
			httpx.RespondError(c, apperrors.Validation("from must be an RFC 3339 time.", nil))
			return
		}
	}
	if raw := c.Query("to"); raw != "" {
		if to, err = time.Parse(time.RFC3339, raw); err != nil {
			httpx.RespondError(c, apperrors.Validation("to must be an RFC 3339 time.", nil))
			return
		}
	}
	result, err := h.service.Insights(c, actor, strings.TrimSpace(c.Query("branch_id")), from, to)
	if err != nil {
		httpx.RespondError(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": result})
}

func RegisterRoutes(root *gin.RouterGroup, handler *Handler) {
	if handler == nil {
		return
	}
	root.GET("/analytics/insights", handler.Insights)
}
