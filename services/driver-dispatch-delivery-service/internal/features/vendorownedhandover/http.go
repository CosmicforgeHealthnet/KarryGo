package vendorownedhandover

import (
	"errors"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/authority"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
	"cosmicforge/logistics/shared/go/serviceauth"
)

type Handler struct{ service *Service }

func NewHandler(s *Service) *Handler { return &Handler{service: s} }

// RegisterReceiverCredentialRead exposes delivery credentials only to the
// account explicitly bound in the frozen receiver snapshot. A phone contact
// without that account fails at Bind before any challenge is issued.
func RegisterReceiverCredentialRead(engine *gin.Engine, h *Handler, customerSigner *sharedauth.TokenSigner) {
	if h == nil || h.service == nil || !h.service.Enabled() {
		return
	}
	// The customer app's route: under /api/v1/customer/dispatch, which the API
	// gateway forwards to Dispatch with a customer token. It needs only the
	// mission (the order's own-rider delivery), not the challenge reference.
	app := engine.Group("/api/v1/customer/dispatch/vendor-owned/missions")
	app.Use(sharedauth.BearerMiddleware(customerSigner, "customer", "customer"))
	app.GET("/:missionRef/delivery-code", func(c *gin.Context) {
		claims, ok := sharedauth.ClaimsFromContext(c)
		if !ok || claims.Subject == "" {
			httpx.Abort(c, apperrors.Unauthorized("Receiver authentication is required.", nil))
			return
		}
		result, err := h.service.ReadCurrentCredential(c, c.Param("missionRef"), Delivery, claims.Subject)
		if err != nil {
			fail(c, err)
			return
		}
		c.Header("Cache-Control", "no-store")
		c.JSON(http.StatusOK, gin.H{"success": true, "data": result})
	})

	receiver := engine.Group("/api/v1/customer/vendor-owned/missions")
	receiver.Use(sharedauth.BearerMiddleware(customerSigner, "customer", "customer"))
	receiver.GET("/:missionRef/handover/delivery/credential", func(c *gin.Context) {
		claims, ok := sharedauth.ClaimsFromContext(c)
		if !ok || claims.Subject == "" {
			httpx.Abort(c, apperrors.Unauthorized("Receiver authentication is required.", nil))
			return
		}
		result, err := h.service.ReadCurrentCredential(c, c.Param("missionRef"), Delivery, claims.Subject)
		if err != nil {
			fail(c, err)
			return
		}
		c.Header("Cache-Control", "no-store")
		c.JSON(http.StatusOK, gin.H{"success": true, "data": result})
	})
	receiver.GET("/:missionRef/handover/delivery/:challengeRef/credential", func(c *gin.Context) {
		claims, ok := sharedauth.ClaimsFromContext(c)
		if !ok || claims.Subject == "" {
			httpx.Abort(c, apperrors.Unauthorized("Receiver authentication is required.", nil))
			return
		}
		result, err := h.service.ReadCredential(c, c.Param("missionRef"), c.Param("challengeRef"), Delivery, claims.Subject)
		if err != nil {
			fail(c, err)
			return
		}
		c.JSON(http.StatusOK, gin.H{"success": true, "data": result})
	})
}

func Register(group *gin.RouterGroup, h *Handler, verifier *serviceauth.Verifier, db *pgxpool.Pool) {
	if h == nil || h.service == nil || !h.service.Enabled() || verifier == nil {
		return
	}
	g := group.Group("/commerce/vendor-owned/missions")
	g.Use(authority.ServiceBoundary(verifier, authority.NewPostgresNonceClaimer(db), []string{"vendor-service"})...)
	g.POST("", h.bind)
	g.GET("/:missionRef/handover/:stage", h.read)
	g.POST("/:missionRef/handover/:stage/confirm", h.confirm)
	g.POST("/:missionRef/handover/:stage/resend", h.resend)
	g.POST("/:missionRef/reassignments", h.reassign)
	g.POST("/:missionRef/receiver-changes", h.changeReceiver)
	g.POST("/:missionRef/cancellations", h.cancel)
	g.POST("/:missionRef/returns", h.issueReturn)
	g.GET("/:missionRef/provider-credentials/:stage/:challengeRef", h.providerCredential)
}

// providerCredential gives Vendor the live pickup or return code for the
// mission's bound rider, so the rider's app can show it to branch staff. The
// repository refuses any holder but the mission's provider; delivery codes
// stay with the receiver's own route. Vendor passes it through and never
// stores it.
func (h *Handler) providerCredential(c *gin.Context) {
	stage := Stage(strings.ToUpper(c.Param("stage")))
	provider := strings.TrimSpace(c.Query("provider_ref"))
	if stage == Delivery || provider == "" {
		fail(c, ErrInvalid)
		return
	}
	result, err := h.service.ReadCredential(c, c.Param("missionRef"), c.Param("challengeRef"), stage, provider)
	if err != nil {
		fail(c, err)
		return
	}
	c.Header("Cache-Control", "no-store")
	c.JSON(http.StatusOK, gin.H{"success": true, "data": result})
}

func (h *Handler) issueReturn(c *gin.Context) {
	o, err := h.service.IssueReturn(c, c.Param("missionRef"), c.GetHeader("Idempotency-Key"), c.GetHeader("X-Correlation-ID"))
	respond(c, http.StatusCreated, o, err)
}

func (h *Handler) bind(c *gin.Context) {
	var b MissionBinding
	if c.ShouldBindJSON(&b) != nil {
		fail(c, ErrInvalid)
		return
	}
	b.OperationRef = strings.TrimSpace(c.GetHeader("Idempotency-Key"))
	b.CorrelationID = c.GetHeader("X-Correlation-ID")
	o, err := h.service.Bind(c, b)
	respond(c, http.StatusCreated, o, err)
}
func (h *Handler) read(c *gin.Context) {
	o, err := h.service.Read(c, c.Param("missionRef"), Stage(strings.ToUpper(c.Param("stage"))))
	respond(c, http.StatusOK, o, err)
}
func (h *Handler) confirm(c *gin.Context) {
	var in ConfirmCommand
	if c.ShouldBindJSON(&in) != nil {
		fail(c, ErrInvalid)
		return
	}
	in.MissionRef = c.Param("missionRef")
	in.Stage = Stage(strings.ToUpper(c.Param("stage")))
	in.OperationRef = strings.TrimSpace(c.GetHeader("Idempotency-Key"))
	caller, _ := c.Get("service_name")
	o, err := h.service.Confirm(c, in, stringValue(caller), c.GetHeader("X-Correlation-ID"))
	respond(c, http.StatusOK, o, err)
}
func (h *Handler) resend(c *gin.Context) {
	var in struct {
		ProviderRef string `json:"provider_ref"`
	}
	if c.ShouldBindJSON(&in) != nil {
		fail(c, ErrInvalid)
		return
	}
	caller, _ := c.Get("service_name")
	o, err := h.service.Resend(c, c.Param("missionRef"), Stage(strings.ToUpper(c.Param("stage"))), in.ProviderRef, c.GetHeader("Idempotency-Key"), stringValue(caller), c.GetHeader("X-Correlation-ID"))
	respond(c, http.StatusOK, o, err)
}
func (h *Handler) reassign(c *gin.Context) {
	var in ChangeCommand
	if c.ShouldBindJSON(&in) != nil {
		fail(c, ErrInvalid)
		return
	}
	in.MissionRef = c.Param("missionRef")
	in.OperationRef = c.GetHeader("Idempotency-Key")
	o, err := h.service.Reassign(c, in, c.GetHeader("X-Correlation-ID"))
	respond(c, http.StatusOK, o, err)
}
func (h *Handler) changeReceiver(c *gin.Context) {
	var in ChangeCommand
	if c.ShouldBindJSON(&in) != nil {
		fail(c, ErrInvalid)
		return
	}
	in.MissionRef = c.Param("missionRef")
	in.OperationRef = c.GetHeader("Idempotency-Key")
	o, err := h.service.ChangeReceiver(c, in, c.GetHeader("X-Correlation-ID"))
	respond(c, http.StatusOK, o, err)
}
func (h *Handler) cancel(c *gin.Context) {
	err := h.service.Cancel(c, c.Param("missionRef"), c.GetHeader("Idempotency-Key"), c.GetHeader("X-Correlation-ID"))
	if err != nil {
		fail(c, err)
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"status": "CANCELLED"}})
}
func respond(c *gin.Context, status int, o Observation, err error) {
	if err != nil {
		fail(c, err)
		return
	}
	c.JSON(status, gin.H{"success": true, "data": o})
}
func fail(c *gin.Context, err error) {
	status := http.StatusConflict
	code := "HANDOVER_REJECTED"
	switch {
	case errors.Is(err, ErrInvalid):
		status = http.StatusBadRequest
		code = "HANDOVER_SCOPE_INVALID"
	case errors.Is(err, ErrNotFound):
		status = http.StatusNotFound
		code = "HANDOVER_NOT_FOUND"
	case errors.Is(err, ErrDisabled):
		status = http.StatusServiceUnavailable
		code = "HANDOVER_NOT_AVAILABLE"
	case errors.Is(err, ErrReceiverSecureChannelRequired):
		status = http.StatusPreconditionFailed
		code = "RECEIVER_SECURE_CHANNEL_REQUIRED"
	case errors.Is(err, ErrRateLimited):
		status = http.StatusTooManyRequests
		code = "HANDOVER_RATE_LIMITED"
	}
	c.JSON(status, gin.H{"success": false, "error": gin.H{"code": code}})
}
func stringValue(v any) string { s, _ := v.(string); return strings.TrimSpace(s) }
