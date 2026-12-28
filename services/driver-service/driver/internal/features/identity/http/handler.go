// Package http serves the driver account under /api/v1/driver.
package http

import (
	nethttp "net/http"
	"strings"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/usecases"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/httpx"
)

const sessionContextKey = "driver_session"

type Handler struct {
	service  *usecases.Service
	otpDebug bool
}

func NewHandler(service *usecases.Service, otpDebug bool) *Handler {
	return &Handler{service: service, otpDebug: otpDebug}
}

// Register mounts the routes on the service's API group (/api/v1/driver).
func (h *Handler) Register(group *gin.RouterGroup) {
	auth := group.Group("/auth")
	auth.POST("/start", h.start)
	auth.POST("/verify", h.verify)
	auth.POST("/refresh", h.refresh)
	auth.POST("/logout", h.logout)

	signedIn := group.Group("", h.requireSession)
	signedIn.GET("/me", h.me)
	signedIn.GET("/enrollments", h.enrollments)
	signedIn.POST("/enrollments", h.enroll)
	signedIn.POST("/modes/:line/session", h.modeSession)
}

func ok(c *gin.Context, status int, data any) {
	c.JSON(status, gin.H{"success": true, "data": data})
}

// requireSession accepts a driver access token whose session is still live.
func (h *Handler) requireSession(c *gin.Context) {
	fields := strings.Fields(c.GetHeader("Authorization"))
	if len(fields) != 2 || !strings.EqualFold(fields[0], "Bearer") {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return
	}
	session, err := h.service.Authenticate(c.Request.Context(), fields[1])
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	c.Set(sessionContextKey, session)
	c.Next()
}

func sessionOf(c *gin.Context) driverlink.Session {
	session, _ := c.Get(sessionContextKey)
	s, _ := session.(driverlink.Session)
	return s
}

type startRequest struct {
	Phone string `json:"phone"`
	Email string `json:"email"`
}

type startResponse struct {
	ChallengeID string `json:"challenge_id"`
	ExpiresIn   int64  `json:"expires_in"`
	DebugOTP    string `json:"debug_otp,omitempty"`
}

func (h *Handler) start(c *gin.Context) {
	var req startRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		httpx.Abort(c, apperrors.BadRequest("The request body is not valid JSON.", err))
		return
	}
	result, err := h.service.Start(c.Request.Context(), req.Phone, req.Email)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	resp := startResponse{ChallengeID: result.ChallengeID, ExpiresIn: result.ExpiresIn}
	if h.otpDebug {
		resp.DebugOTP = result.DebugOTP
	}
	ok(c, nethttp.StatusCreated, resp)
}

type verifyRequest struct {
	Phone       string  `json:"phone"`
	Email       string  `json:"email"`
	OTP         string  `json:"otp"`
	ChallengeID string  `json:"challenge_id"`
	DeviceID    *string `json:"device_id"`
}

func (h *Handler) verify(c *gin.Context) {
	var req verifyRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		httpx.Abort(c, apperrors.BadRequest("The request body is not valid JSON.", err))
		return
	}
	result, err := h.service.Verify(c.Request.Context(), usecases.VerifyInput{
		Phone: req.Phone, Email: req.Email, OTP: req.OTP, ChallengeID: req.ChallengeID,
		DeviceID: req.DeviceID, UserAgent: c.Request.UserAgent(), IPAddress: c.ClientIP(),
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, nethttp.StatusOK, result)
}

type refreshRequest struct {
	RefreshToken string  `json:"refresh_token"`
	DeviceID     *string `json:"device_id"`
}

func (h *Handler) refresh(c *gin.Context) {
	var req refreshRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		httpx.Abort(c, apperrors.BadRequest("The request body is not valid JSON.", err))
		return
	}
	result, err := h.service.Refresh(c.Request.Context(), usecases.RefreshInput{
		RefreshToken: req.RefreshToken, DeviceID: req.DeviceID,
		UserAgent: c.Request.UserAgent(), IPAddress: c.ClientIP(),
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, nethttp.StatusOK, result)
}

func (h *Handler) logout(c *gin.Context) {
	var req refreshRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		httpx.Abort(c, apperrors.BadRequest("The request body is not valid JSON.", err))
		return
	}
	if err := h.service.Logout(c.Request.Context(), req.RefreshToken); err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, nethttp.StatusOK, gin.H{"signed_out": true})
}

func (h *Handler) me(c *gin.Context) {
	result, err := h.service.Me(c.Request.Context(), sessionOf(c).DriverID)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, nethttp.StatusOK, result)
}

func (h *Handler) enrollments(c *gin.Context) {
	views, err := h.service.EnrollmentViews(c.Request.Context(), sessionOf(c).DriverID, true)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, nethttp.StatusOK, gin.H{"enrollments": views})
}

type enrollRequest struct {
	ServiceLine string `json:"service_line"`
}

func (h *Handler) enroll(c *gin.Context) {
	var req enrollRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		httpx.Abort(c, apperrors.BadRequest("The request body is not valid JSON.", err))
		return
	}
	view, created, err := h.service.Enroll(c.Request.Context(), sessionOf(c).DriverID, req.ServiceLine)
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	status := nethttp.StatusOK
	if created {
		status = nethttp.StatusCreated
	}
	ok(c, status, gin.H{"enrollment": view, "created": created})
}

func (h *Handler) modeSession(c *gin.Context) {
	result, err := h.service.ModeSession(c.Request.Context(), sessionOf(c), c.Param("line"))
	if err != nil {
		httpx.Abort(c, err)
		return
	}
	ok(c, nethttp.StatusOK, result)
}
