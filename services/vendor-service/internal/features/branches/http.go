package branches

import (
	"context"
	"net/http"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

type Lister interface {
	List(ctx context.Context, q Query) (Page, error)
}

type Handler struct {
	lister       Lister
	capabilities []string
}

// NewHandler binds a directory to one commerce domain; capabilities is the
// closed set of capability types that domain may list.
func NewHandler(lister Lister, capabilities []string) *Handler {
	return &Handler{lister: lister, capabilities: append([]string(nil), capabilities...)}
}

func (h *Handler) List(c *gin.Context) {
	q, err := ParseQuery(c.Query("lat"), c.Query("lng"), c.Query("limit"), c.Query("offset"))
	if err != nil {
		httpx.RespondError(c, err)
		return
	}
	q.Capabilities = h.capabilities
	page, err := h.lister.List(c.Request.Context(), q)
	if err != nil {
		httpx.RespondError(c, apperrors.Internal("Could not load stores.", err))
		return
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusOK, gin.H{"success": true, "data": page})
}

// RegisterCustomerRoutes mounts GET <prefix>/branches; the caller supplies
// the customer bearer, domain gate and rate limit as guards.
func RegisterCustomerRoutes(group *gin.RouterGroup, prefix string, handler *Handler, guards ...gin.HandlerFunc) {
	if group == nil || handler == nil {
		return
	}
	chain := append(append([]gin.HandlerFunc{}, guards...), handler.List)
	group.GET(prefix+"/branches", chain...)
}
