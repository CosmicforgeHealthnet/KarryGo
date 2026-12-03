package supporthttp

import (
	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

// RouteOption adjusts RegisterRoutes. Options are additive so existing
// callers keep their behaviour.
type RouteOption func(*routeOptions)

type routeOptions struct {
	fleetComplaintRead bool
}

// WithFleetComplaintRead lets fleet-partner-service read GET
// /admin/complaints/:id for complaints carrying its X-Organization-ID (W8,
// gap 60-4). Off by default: Fleet's call is then refused with 403 as before.
func WithFleetComplaintRead(enabled bool) RouteOption {
	return func(o *routeOptions) { o.fleetComplaintRead = enabled }
}

// adminGetComplaintByCaller keeps the admin-backoffice read unchanged and adds
// Fleet's organization-scoped, minimized read on the same path, which is the
// path Fleet's reference validator already calls.
func (h *Handler) adminGetComplaintByCaller(fleetEnabled bool) gin.HandlerFunc {
	return func(c *gin.Context) {
		caller, _ := c.Get("service_name")
		switch name, _ := caller.(string); {
		case name == "admin-backoffice-service":
			h.AdminGetComplaint(c)
		case name == "fleet-partner-service" && fleetEnabled:
			h.OrganizationGetComplaint(c)
		default:
			httpx.RespondError(c, apperrors.Forbidden("Service is not allowed to call this endpoint.", nil))
			c.Abort()
		}
	}
}

// OrganizationGetComplaint returns only what an organization may know about
// its own case: identity, classification, state and timestamps. Complainant
// contact details, description and chat stay with support and admin.
func (h *Handler) OrganizationGetComplaint(c *gin.Context) {
	complaint, err := h.service.GetOrganizationComplaint(c.Request.Context(), c.Param("id"), c.GetHeader("X-Organization-ID"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	respondOK(c, gin.H{
		"id":                     complaint.ID,
		"organization_reference": *complaint.OrganizationReference,
		"service_type":           complaint.ServiceType,
		"category":               complaint.Category,
		"priority":               complaint.Priority,
		"status":                 complaint.Status,
		"source_version":         complaint.SourceVersion,
		"created_at":             complaint.CreatedAt,
		"updated_at":             complaint.UpdatedAt,
	})
}
