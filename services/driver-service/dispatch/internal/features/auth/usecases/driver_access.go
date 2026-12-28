package authusecases

import (
	"context"
	"time"

	authclients "cosmicforge/logistics/services/driver-service/dispatch/internal/features/auth/clients"
	authmodels "cosmicforge/logistics/services/driver-service/dispatch/internal/features/auth/models"
	"cosmicforge/logistics/shared/go/apperrors"
)

// DriverAccessResult is a dispatch access token for a rider who signed in
// once, through the driver account, instead of through dispatch's own sign-in.
type DriverAccessResult struct {
	AccessToken string
	ExpiresAt   time.Time
	TokenResult TokenResult
}

// DriverAccess issues a dispatch access token for riderID, bound to the
// dispatch session sessionID (derived by the caller from the driver session).
//
// It runs what dispatch's own sign-in runs once the code is checked: a
// suspended or deleted rider is refused, and the Fleet membership read fails
// the call rather than guessing a mode. The session row it ensures carries a
// refresh hash nobody holds, so it can never be refreshed; it exists so
// features that check the session (chat) accept the token, and
// EndDriverSession revokes it.
func (u *AuthUsecase) DriverAccess(ctx context.Context, riderID, sessionID string) (DriverAccessResult, error) {
	identity, ok, err := u.identities.GetByID(ctx, riderID)
	if err != nil {
		return DriverAccessResult{}, err
	}
	if !ok {
		return DriverAccessResult{}, apperrors.NotFound("Rider account could not be found.", nil)
	}
	if !identity.CanCreateSession() {
		return DriverAccessResult{}, apperrors.Forbidden("This account cannot create a session.", nil)
	}
	compatibility, err := u.readProviderCompatibility(ctx, identity.ID)
	if err != nil {
		return DriverAccessResult{}, err
	}
	if err := u.ensureDriverSession(ctx, identity, sessionID); err != nil {
		return DriverAccessResult{}, err
	}
	token, expiresAt, err := u.tokens.GenerateAccessToken(identity.ID, identity.PhoneNumber, sessionID)
	if err != nil {
		return DriverAccessResult{}, apperrors.Internal("Access token could not be generated.", err)
	}
	result := TokenResult{
		ProviderID:       identity.ID,
		Role:             authmodels.RoleDispatchProvider,
		TokenType:        "Bearer",
		AccessToken:      token,
		ExpiresInSeconds: u.tokens.AccessTTLSeconds(),
	}
	applyTokenCompatibility(&result, compatibility, u.membership != nil)
	return DriverAccessResult{AccessToken: token, ExpiresAt: expiresAt, TokenResult: result}, nil
}

// EndDriverSession revokes the dispatch session DriverAccess made. A session
// that was never made is not an error.
func (u *AuthUsecase) EndDriverSession(ctx context.Context, sessionID string) error {
	_, found, err := u.sessions.repository.GetByID(ctx, sessionID)
	if err != nil || !found {
		return err
	}
	return u.sessions.repository.Revoke(ctx, sessionID)
}

// EnrollDriver returns the dispatch rider account for a phone the driver has
// proved they own, creating it exactly as dispatch's sign-in does for a new
// number. Dispatch accounts are keyed by phone, so an email alone cannot
// join.
func (u *AuthUsecase) EnrollDriver(ctx context.Context, phone string) (authmodels.Identity, error) {
	if phone == "" {
		return authmodels.Identity{}, apperrors.Validation("Bike delivery needs a phone number. Sign in with your phone number to join.", nil)
	}
	return u.identities.UpsertByPhone(ctx, phone, authmodels.Signup{})
}

func (u *AuthUsecase) ensureDriverSession(ctx context.Context, identity authmodels.Identity, sessionID string) error {
	repo := u.sessions.repository
	session, found, err := repo.GetByID(ctx, sessionID)
	if err != nil {
		return err
	}
	if found {
		if session.DispatchRiderID != identity.ID || !session.IsActive(u.sessions.now()) {
			return apperrors.Unauthorized("Your session has ended. Please sign in again.", nil)
		}
		return nil
	}
	secret, err := u.sessions.GenerateSecureToken(32)
	if err != nil {
		return apperrors.Internal("Session could not be created.", err)
	}
	_, createErr := repo.Create(ctx, authmodels.Session{
		ID:               sessionID,
		DispatchRiderID:  identity.ID,
		PhoneNumber:      identity.PhoneNumber,
		RefreshTokenHash: u.sessions.HashRefreshToken(secret),
		UserAgent:        "driver-account",
		ExpiresAt:        u.sessions.now().Add(u.sessions.ttl),
	})
	if createErr == nil {
		// Dispatch's own sign-in announces every new session; the rider's
		// profile row is created from that event (profile subscriber).
		return u.publishSessionCreated(ctx, identity, sessionID)
	}
	// A concurrent request may have created it first.
	if again, found, err := repo.GetByID(ctx, sessionID); err == nil && found && again.DispatchRiderID == identity.ID && again.IsActive(u.sessions.now()) {
		return nil
	}
	return createErr
}

func (u *AuthUsecase) publishSessionCreated(ctx context.Context, identity authmodels.Identity, sessionID string) error {
	if u.publisher == nil {
		return nil
	}
	err := u.publisher.PublishSessionCreated(ctx, authclients.SessionCreatedEvent{
		Event:       authclients.TopicSessionCreated,
		ProviderID:  identity.ID,
		PhoneNumber: identity.PhoneNumber,
		Role:        authmodels.RoleDispatchProvider,
		SessionID:   sessionID,
		CreatedAt:   time.Now().UTC(),
	})
	if err != nil {
		return apperrors.Internal("Session event publishing failed.", err)
	}
	return nil
}
