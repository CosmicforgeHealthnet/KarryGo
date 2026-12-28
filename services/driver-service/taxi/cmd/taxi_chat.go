package main

import (
	"context"
	"errors"
	"time"

	"github.com/gin-gonic/gin"

	providerauthmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/models"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/commcontract/driverchat"
	"cosmicforge/logistics/shared/go/httpx"
)

type taxiProviders interface {
	GetByID(ctx context.Context, id string) (providerauthmodels.Provider, error)
}

type taxiSessions interface {
	GetByID(ctx context.Context, id string) (providerauthmodels.RefreshSession, error)
}

// taxiChatAdmit lets a driver chat only while their sign-in session is live
// and their account active, so signing out or a suspension cuts chat off at
// once rather than when the access token expires.
func taxiChatAdmit(providers taxiProviders, sessions taxiSessions) driverchat.Admit {
	signedOut := apperrors.Unauthorized("Your session has ended. Please sign in again.", nil)
	return func(ctx context.Context, driverID, sessionID string) (string, error) {
		if sessionID == "" {
			return "", signedOut
		}
		session, err := sessions.GetByID(ctx, sessionID)
		var app *apperrors.Error
		if errors.As(err, &app) {
			return "", signedOut
		}
		if err != nil {
			return "", apperrors.Unavailable("Chat is temporarily unavailable.", err)
		}
		if session.ProviderID != driverID || !session.IsActive(time.Now()) {
			return "", signedOut
		}
		provider, err := providers.GetByID(ctx, driverID)
		if errors.As(err, &app) {
			return "", signedOut
		}
		if err != nil {
			return "", apperrors.Unavailable("Chat is temporarily unavailable.", err)
		}
		if provider.AccountStatus != providerauthmodels.AccountStatusActive {
			return "", apperrors.Forbidden("Chat is not available on this account.", nil)
		}
		return provider.FirstName, nil
	}
}

// taxiChatWho reads the driver and session the bearer token named.
func taxiChatWho(c *gin.Context) (string, string, bool) {
	claims, ok := sharedauth.ClaimsFromContext(c)
	if !ok {
		httpx.Abort(c, apperrors.Unauthorized("Authentication is required.", nil))
		return "", "", false
	}
	return claims.Subject, claims.SessionID, true
}
