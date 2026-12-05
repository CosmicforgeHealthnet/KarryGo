// Package http exposes pricing geography administration on the signed admin
// surface (/internal/pricing/v1/admin/geography). Reads cover countries,
// states, markets, zones, zone shapes and consumer mappings; writes are the
// geography change lifecycle. Bridge callers are limited to their delegated
// market; country, state and market creation are not offered here.
package http

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"

	"github.com/gin-gonic/gin"

	approvalmodels "cosmicforge/logistics/services/pricing-service/internal/features/approvals/models"
	"cosmicforge/logistics/services/pricing-service/internal/features/geography/models"
	"cosmicforge/logistics/services/pricing-service/internal/features/geography/usecases"
	"cosmicforge/logistics/services/pricing-service/internal/platform/operators"
	"cosmicforge/logistics/services/pricing-service/internal/platform/servicetrust"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

// Handler serves geography administration.
type Handler struct{ geo *usecases.Service }

// NewHandler builds the handler.
func NewHandler(geo *usecases.Service) *Handler { return &Handler{geo: geo} }

// Register mounts the routes on the admin group, which already enforces
// signing, single-use nonces, the admin caller allowlist and idempotency.
func (h *Handler) Register(group *gin.RouterGroup) {
	g := group.Group("/geography")
	g.GET("/countries", h.Countries)
	g.GET("/states", h.States)
	g.GET("/markets", h.Markets)
	g.GET("/markets/:id", h.Market)
	g.GET("/markets/:id/zones", h.Zones)
	g.GET("/zones/:id", h.Zone)
	g.GET("/zones/:id/versions", h.ZoneVersions)
	g.GET("/zones/:id/mappings", h.Mappings)
	g.GET("/changes", h.Changes)
	g.GET("/changes/:id", h.Change)
	g.POST("/changes", h.Draft)
	g.POST("/changes/:id/submit", h.Submit)
	g.POST("/changes/:id/approve", h.Approve)
	g.POST("/changes/:id/reject", h.Reject)
	g.POST("/changes/:id/activate", h.Activate)
}

type actorRequest struct {
	PerformedBy     string `json:"performed_by"`
	Reason          string `json:"reason"`
	HQApprovalID    string `json:"hq_approval_id,omitempty"`
	HQApproverRef   string `json:"hq_approver_ref,omitempty"`
	ExpectedVersion int64  `json:"expected_version"`
}

type draftRequest struct {
	actorRequest
	Kind     string          `json:"kind"`
	MarketID string          `json:"market_id"`
	Payload  json.RawMessage `json:"payload"`
}

func respond(c *gin.Context, err error) {
	switch {
	case errors.Is(err, servicetrust.ErrAdminScope):
		httpx.Abort(c, apperrors.Forbidden("The delegated Admin scope does not authorize this Pricing resource.", err))
	case errors.Is(err, operators.ErrInvalidHQApproval):
		httpx.Abort(c, apperrors.Forbidden("The forwarded Centralized Admin approval is not valid for this request.", err))
	case errors.Is(err, approvalmodels.ErrSelfApproval):
		httpx.Abort(c, apperrors.Forbidden("You cannot approve a change you requested. A second person must decide it.", err))
	case errors.Is(err, operators.ErrMissingRole):
		httpx.Abort(c, apperrors.Forbidden("This operator does not hold the role required for this action.", err))
	case errors.Is(err, operators.ErrUnknownOperator):
		httpx.Abort(c, apperrors.Forbidden("performed_by is not a known active pricing operator.", err))
	case errors.Is(err, models.ErrStaleChange):
		httpx.Abort(c, apperrors.Conflict("The geography change moved on since it was read. Read it again before retrying.", err))
	case errors.Is(err, models.ErrChangeState), errors.Is(err, approvalmodels.ErrAlreadyDecided), errors.Is(err, approvalmodels.ErrSubjectChanged):
		httpx.Abort(c, apperrors.Conflict(err.Error(), err))
	case errors.Is(err, models.ErrNotFound), errors.Is(err, approvalmodels.ErrNotFound):
		httpx.Abort(c, apperrors.NotFound("Not found.", err))
	default:
		httpx.Abort(c, apperrors.BadRequest(err.Error(), err))
	}
}

func ok(c *gin.Context, data any) { c.JSON(http.StatusOK, gin.H{"success": true, "data": data}) }

// market checks a bridge caller may act on marketID.
func market(c *gin.Context, marketID string) error {
	scope, scoped, err := servicetrust.BridgeScope(c)
	if err != nil || !scoped {
		return err
	}
	if marketID != scope.Market {
		return servicetrust.ErrAdminScope
	}
	return nil
}

func (h *Handler) zoneInScope(c *gin.Context, zoneID string) error {
	zone, err := h.geo.Zone(c.Request.Context(), zoneID)
	if err != nil {
		return err
	}
	return market(c, zone.MarketID)
}

func (h *Handler) changeInScope(c *gin.Context, id string) error {
	change, err := h.geo.Change(c.Request.Context(), id)
	if err != nil {
		return err
	}
	return market(c, change.MarketID)
}

// Countries lists pricing countries (reference data).
func (h *Handler) Countries(c *gin.Context) {
	if _, _, err := servicetrust.BridgeScope(c); err != nil {
		respond(c, err)
		return
	}
	rows, err := h.geo.Countries(c.Request.Context())
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, gin.H{"countries": rows})
}

// States lists states (reference data).
func (h *Handler) States(c *gin.Context) {
	if _, _, err := servicetrust.BridgeScope(c); err != nil {
		respond(c, err)
		return
	}
	rows, err := h.geo.States(c.Request.Context(), c.Query("country_code"))
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, gin.H{"states": rows})
}

// Markets lists markets; a bridge caller sees only its delegated market.
func (h *Handler) Markets(c *gin.Context) {
	scope, _, err := servicetrust.BridgeScope(c)
	if err != nil {
		respond(c, err)
		return
	}
	rows, err := h.geo.Markets(c.Request.Context(), scope.Market)
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, gin.H{"markets": rows})
}

// Market returns one market.
func (h *Handler) Market(c *gin.Context) {
	if err := market(c, c.Param("id")); err != nil {
		respond(c, err)
		return
	}
	row, err := h.geo.Market(c.Request.Context(), c.Param("id"))
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, row)
}

// Zones lists a market's zones with their current shape.
func (h *Handler) Zones(c *gin.Context) {
	if err := market(c, c.Param("id")); err != nil {
		respond(c, err)
		return
	}
	rows, err := h.geo.Zones(c.Request.Context(), c.Param("id"))
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, gin.H{"zones": rows})
}

// Zone returns one zone.
func (h *Handler) Zone(c *gin.Context) {
	if err := h.zoneInScope(c, c.Param("id")); err != nil {
		respond(c, err)
		return
	}
	row, err := h.geo.Zone(c.Request.Context(), c.Param("id"))
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, row)
}

// ZoneVersions lists a zone's immutable shapes.
func (h *Handler) ZoneVersions(c *gin.Context) {
	if err := h.zoneInScope(c, c.Param("id")); err != nil {
		respond(c, err)
		return
	}
	rows, err := h.geo.ZoneVersions(c.Request.Context(), c.Param("id"))
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, gin.H{"versions": rows})
}

// Mappings lists the consumer-zone mappings onto a zone.
func (h *Handler) Mappings(c *gin.Context) {
	if err := h.zoneInScope(c, c.Param("id")); err != nil {
		respond(c, err)
		return
	}
	rows, err := h.geo.Mappings(c.Request.Context(), c.Param("id"))
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, gin.H{"mappings": rows})
}

// Changes lists geography changes; a bridge caller sees only its market.
func (h *Handler) Changes(c *gin.Context) {
	scope, scoped, err := servicetrust.BridgeScope(c)
	if err != nil {
		respond(c, err)
		return
	}
	marketID := c.Query("market_id")
	if scoped {
		if marketID != "" && marketID != scope.Market {
			respond(c, servicetrust.ErrAdminScope)
			return
		}
		marketID = scope.Market
	}
	rows, err := h.geo.Changes(c.Request.Context(), marketID, c.Query("status"))
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, gin.H{"changes": rows})
}

// Change returns one change and its lifecycle.
func (h *Handler) Change(c *gin.Context) {
	detail, err := h.geo.Change(c.Request.Context(), c.Param("id"))
	if err != nil {
		respond(c, err)
		return
	}
	if err := market(c, detail.MarketID); err != nil {
		respond(c, err)
		return
	}
	ok(c, detail)
}

func actorContext(c *gin.Context, a actorRequest) (context.Context, usecases.Actor, error) {
	ctx, err := operators.WithHQApproval(c.Request.Context(), servicetrust.CallerFrom(c), a.PerformedBy, a.HQApprovalID, a.HQApproverRef)
	return ctx, usecases.Actor{PerformedBy: a.PerformedBy, Caller: servicetrust.CallerFrom(c), Reason: a.Reason, RequestID: httpx.GetRequestID(c)}, err
}

// Draft proposes a geography change.
func (h *Handler) Draft(c *gin.Context) {
	var request draftRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Could not read the request body.", err))
		return
	}
	if err := market(c, request.MarketID); err != nil {
		respond(c, err)
		return
	}
	ctx, actor, err := actorContext(c, request.actorRequest)
	if err != nil {
		respond(c, err)
		return
	}
	change, err := h.geo.Draft(ctx, actor, usecases.DraftInput{Kind: request.Kind, MarketID: request.MarketID, Payload: request.Payload})
	if err != nil {
		respond(c, err)
		return
	}
	c.JSON(http.StatusCreated, gin.H{"success": true, "data": change})
}

func (h *Handler) transition(c *gin.Context, step func(context.Context, usecases.Actor, string, int64) (models.Change, error)) {
	var request actorRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Could not read the request body.", err))
		return
	}
	if request.ExpectedVersion < 1 {
		httpx.Abort(c, apperrors.BadRequest("expected_version must be the change version read before acting.", errors.New("expected_version "+strconv.FormatInt(request.ExpectedVersion, 10))))
		return
	}
	if err := h.changeInScope(c, c.Param("id")); err != nil {
		respond(c, err)
		return
	}
	ctx, actor, err := actorContext(c, request)
	if err != nil {
		respond(c, err)
		return
	}
	change, err := step(ctx, actor, c.Param("id"), request.ExpectedVersion)
	if err != nil {
		respond(c, err)
		return
	}
	ok(c, change)
}

// Submit opens the four-eye approval.
func (h *Handler) Submit(c *gin.Context) { h.transition(c, h.geo.Submit) }

// Approve accepts a submitted change. It does not apply it.
func (h *Handler) Approve(c *gin.Context) {
	h.transition(c, func(ctx context.Context, a usecases.Actor, id string, v int64) (models.Change, error) {
		return h.geo.Decide(ctx, a, id, v, true)
	})
}

// Reject refuses a submitted change.
func (h *Handler) Reject(c *gin.Context) {
	h.transition(c, func(ctx context.Context, a usecases.Actor, id string, v int64) (models.Change, error) {
		return h.geo.Decide(ctx, a, id, v, false)
	})
}

// Activate applies an approved change.
func (h *Handler) Activate(c *gin.Context) { h.transition(c, h.geo.Activate) }
