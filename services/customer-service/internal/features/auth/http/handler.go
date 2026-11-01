package authhttp

import (
	nethttp "net/http"

	"github.com/gin-gonic/gin"

	authusecases "cosmicforge/logistics/services/customer-service/internal/features/auth/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/httpx"
)

type AuthHandler struct {
	auth *authusecases.AuthService
}

func NewAuthHandler(auth *authusecases.AuthService) *AuthHandler {
	return &AuthHandler{auth: auth}
}

func (h *AuthHandler) StartAuth(c *gin.Context) {
	var request startAuthRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}

	result, err := h.auth.StartAuth(c.Request.Context(), authusecases.StartAuthInput{
		Phone: request.Phone,
		Email: request.Email,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}

	respond(c, nethttp.StatusCreated, result)
}

func (h *AuthHandler) VerifyAuth(c *gin.Context) {
	var request verifyAuthRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}

	result, err := h.auth.VerifyAuth(c.Request.Context(), authusecases.VerifyAuthInput{
		Phone:       request.Phone,
		Email:       request.Email,
		OTP:         request.OTP,
		ChallengeID: request.ChallengeID,
		DeviceID:    request.DeviceID,
		UserAgent:   c.Request.UserAgent(),
		IPAddress:   c.ClientIP(),

		ReferralLinkCode: request.ReferralLinkCode,
		ReferralCode:     request.ReferralCode,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}

	respondOK(c, result)
}

func (h *AuthHandler) Refresh(c *gin.Context) {
	var request refreshRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}

	result, err := h.auth.Refresh(c.Request.Context(), authusecases.RefreshInput{
		RefreshToken: request.RefreshToken,
		DeviceID:     request.DeviceID,
		UserAgent:    c.Request.UserAgent(),
		IPAddress:    c.ClientIP(),
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}

	respondOK(c, result)
}

func (h *AuthHandler) Logout(c *gin.Context) {
	var request logoutRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}

	if err := h.auth.Logout(c.Request.Context(), request.RefreshToken); err != nil {
		httpx.Abort(c, err)
		return
	}

	respondOK(c, gin.H{"logged_out": true})
}

func (h *AuthHandler) Me(c *gin.Context) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return
	}

	customer, err := h.auth.Me(c.Request.Context(), claims.Subject)
	if err != nil {
		httpx.Abort(c, err)
		return
	}

	respondOK(c, customer)
}

// StartEmailLink sends a code to an email the signed-in customer wants on
// their account.
func (h *AuthHandler) StartEmailLink(c *gin.Context) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return
	}
	var request startEmailLinkRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}

	result, err := h.auth.StartEmailLink(c.Request.Context(), authusecases.StartEmailLinkInput{
		CustomerID: claims.Subject,
		Email:      request.Email,
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}

	respond(c, nethttp.StatusCreated, result)
}

// VerifyEmailLink checks the code and returns the updated customer, in the
// same shape as GET /me.
func (h *AuthHandler) VerifyEmailLink(c *gin.Context) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return
	}
	var request verifyEmailLinkRequest
	if err := c.ShouldBindJSON(&request); err != nil {
		httpx.Abort(c, apperrors.BadRequest("Request body is invalid.", err))
		return
	}

	customer, err := h.auth.VerifyEmailLink(c.Request.Context(), authusecases.VerifyEmailLinkInput{
		CustomerID:  claims.Subject,
		Email:       request.Email,
		ChallengeID: request.ChallengeID,
		OTP:         request.OTP,
		IPAddress:   c.ClientIP(),
		UserAgent:   c.Request.UserAgent(),
	})
	if err != nil {
		httpx.Abort(c, err)
		return
	}

	respondOK(c, customer)
}

func (h *AuthHandler) DeleteAccount(c *gin.Context) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return
	}

	if err := h.auth.DeleteAccount(c.Request.Context(), claims.Subject); err != nil {
		httpx.Abort(c, err)
		return
	}

	respondOK(c, gin.H{"deleted": true})
}
