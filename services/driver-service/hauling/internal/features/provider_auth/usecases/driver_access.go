package providerauthusecases

import (
	"context"
	"errors"
	"time"

	providerauthmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/models"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
)

// DriverAccessResult is a hauling access token for a driver who signed in once,
// through the driver account, instead of through hauling's own sign-in.
type DriverAccessResult struct {
	AccessToken string
	ExpiresAt   time.Time
	TokenResult TokenResult
}

// DriverAccess issues a hauling access token for providerID, bound to the hauling
// session sessionID (derived by the caller from the driver session).
//
// It runs what hauling's own sign-in runs once the code is checked: the Fleet
// membership summary and corporate context reads, either of which fails the
// call rather than guessing a mode.
// The session row it ensures carries a refresh hash nobody holds, so it can
// never be refreshed; it exists so features that check the session (chat)
// accept the token, and EndDriverSession revokes it.
func (s *AuthService) DriverAccess(ctx context.Context, providerID, sessionID string) (DriverAccessResult, error) {
	provider, err := s.providers.GetByID(ctx, providerID)
	if err != nil {
		return DriverAccessResult{}, err
	}
	fleet, err := s.readFleetContext(ctx, provider.ID)
	if err != nil {
		return DriverAccessResult{}, err
	}
	if err := s.ensureDriverSession(ctx, provider.ID, sessionID); err != nil {
		return DriverAccessResult{}, err
	}

	expiresAt := s.now().Add(s.accessTokenTTL)
	token, err := s.accessSigner.Sign(sharedauth.Claims{
		Subject:   provider.ID,
		Role:      ProviderRole,
		Service:   ProviderService,
		SessionID: sessionID,
		Type:      sharedauth.TokenTypeAccess,
		ExpiresAt: expiresAt.Unix(),
	})
	if err != nil {
		return DriverAccessResult{}, apperrors.Internal("Access token could not be generated.", err)
	}
	result := TokenResult{AccessToken: token, ExpiresIn: int64(s.accessTokenTTL.Seconds()), Provider: provider.Public()}
	fleet.apply(s, &result)
	return DriverAccessResult{AccessToken: token, ExpiresAt: expiresAt, TokenResult: result}, nil
}

// EndDriverSession revokes the hauling session DriverAccess made.
func (s *AuthService) EndDriverSession(ctx context.Context, sessionID string) error {
	return s.sessions.Revoke(ctx, sessionID)
}

// EnrollDriver returns the hauling account for a phone (or, with none, an email)
// the driver has proved they own, creating it exactly as hauling's sign-in does
// for a new number.
func (s *AuthService) EnrollDriver(ctx context.Context, phone, email string) (providerauthmodels.Provider, error) {
	if phone != "" {
		return s.providers.UpsertByPhone(ctx, phone, providerauthmodels.Signup{})
	}
	if email != "" {
		return s.providers.UpsertByEmail(ctx, email, providerauthmodels.Signup{})
	}
	return providerauthmodels.Provider{}, apperrors.Validation("A phone number or email is required.", nil)
}

func (s *AuthService) ensureDriverSession(ctx context.Context, providerID, sessionID string) error {
	session, err := s.sessions.GetByID(ctx, sessionID)
	if err == nil {
		if session.ProviderID != providerID || !session.IsActive(s.now()) {
			return apperrors.Unauthorized("Your session has ended. Please sign in again.", nil)
		}
		return nil
	}
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) {
		return err
	}
	// Not found: create it. A concurrent request may win the insert; read
	// it back instead of failing.
	secret, err := sharedauth.GenerateOpaqueToken(32)
	if err != nil {
		return apperrors.Internal("Session could not be created.", err)
	}
	createErr := s.sessions.Create(ctx, providerauthmodels.RefreshSession{
		ID:               sessionID,
		ProviderID:       providerID,
		RefreshTokenHash: sharedauth.HashRefreshToken(s.refreshSecret, sessionID+"."+secret),
		UserAgent:        "driver-account",
		ExpiresAt:        s.now().Add(s.refreshTokenTTL),
	})
	if createErr == nil {
		return nil
	}
	if again, err := s.sessions.GetByID(ctx, sessionID); err == nil && again.ProviderID == providerID && again.IsActive(s.now()) {
		return nil
	}
	return createErr
}
