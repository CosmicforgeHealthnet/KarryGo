package providers

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/serviceauth"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

// Handler serves the signed source intake.
type Handler struct {
	db      *pgxpool.Pool
	enabled bool
	allowed map[string]bool
}

// New builds the handler. callers is the intake allowlist; a caller can only
// ever submit its own subject types regardless of the allowlist.
func New(db *pgxpool.Pool, enabled bool, callers []string) *Handler {
	allowed := map[string]bool{}
	for _, c := range callers {
		allowed[c] = true
	}
	return &Handler{db: db, enabled: enabled, allowed: allowed}
}

// Register mounts /internal/provider-cases on the API base group.
func Register(g *gin.RouterGroup, h *Handler, v *serviceauth.Verifier) {
	r := g.Group("/internal/provider-cases")
	r.Use(serviceauth.Middleware(v), h.allow, h.nonce)
	r.POST("/cases", h.create)
	r.GET("/cases/:caseRef", h.read)
}

func caller(c *gin.Context) string { v, _ := c.Get("service_name"); s, _ := v.(string); return s }

func (h *Handler) allow(c *gin.Context) {
	if !h.allowed[caller(c)] {
		c.AbortWithStatus(http.StatusForbidden)
		return
	}
	c.Next()
}

func (h *Handler) nonce(c *gin.Context) {
	n := c.GetHeader(serviceauth.HeaderNonce)
	if n == "" {
		c.AbortWithStatus(http.StatusUnauthorized)
		return
	}
	tag, err := h.db.Exec(c, `INSERT INTO verification_service_nonces(caller,nonce,expires_at) VALUES($1,$2,now()+interval '10 minutes') ON CONFLICT DO NOTHING`, caller(c), n)
	if err != nil || tag.RowsAffected() != 1 {
		c.AbortWithStatus(http.StatusUnauthorized)
		return
	}
	c.Next()
}

func (h *Handler) create(c *gin.Context) {
	if !h.enabled {
		c.JSON(http.StatusServiceUnavailable, gin.H{"success": false, "error": gin.H{"code": "PROVIDER_INTAKE_DISABLED"}})
		return
	}
	raw, err := io.ReadAll(io.LimitReader(c.Request.Body, 128<<10))
	if err != nil {
		c.AbortWithStatus(http.StatusBadRequest)
		return
	}
	var req vi.IntakeRequest
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&req) != nil || req.Validate() != nil {
		c.JSON(http.StatusUnprocessableEntity, gin.H{"success": false, "error": gin.H{"code": "validation_failed"}})
		return
	}
	// The authenticated caller is the only possible origin.
	if req.SourceService != caller(c) {
		c.AbortWithStatus(http.StatusForbidden)
		return
	}
	out, replayed, err := Intake(c.Request.Context(), h.db, req)
	switch {
	case errors.Is(err, ErrFingerprint):
		c.JSON(http.StatusConflict, gin.H{"success": false, "error": gin.H{"code": "idempotency_conflict"}})
		return
	case err != nil:
		c.JSON(http.StatusServiceUnavailable, gin.H{"success": false, "error": gin.H{"code": "intake_unavailable"}})
		return
	}
	status := http.StatusCreated
	if replayed {
		status = http.StatusOK
	}
	c.JSON(status, gin.H{"success": true, "data": vi.IntakeResult{CaseID: out.ID, Status: out.Status, SourceVersion: out.SourceVersion, Replayed: replayed}})
}

// read lets a source reconcile its own case (and only its own).
func (h *Handler) read(c *gin.Context) {
	out, err := Get(c.Request.Context(), h.db, c.Param("caseRef"))
	if err != nil || out.SourceService != caller(c) {
		c.AbortWithStatus(http.StatusNotFound)
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": out})
}
