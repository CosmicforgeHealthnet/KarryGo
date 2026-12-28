package usecases

import (
	"context"
	"crypto/hmac"
	"errors"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/models"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
)

// ─── Start ──────────────────────────────────────────────────────────────────

type StartResult struct {
	ChallengeID string `json:"challenge_id"`
	ExpiresIn   int64  `json:"expires_in"`
	// DebugOTP never serializes by itself; the HTTP layer copies it only when
	// debug codes are on.
	DebugOTP string `json:"-"`
}

// Start issues a sign-in code for a phone number or email.
func (s *Service) Start(ctx context.Context, phone, email string) (StartResult, error) {
	id, err := models.NormalizeIdentifier(phone, email)
	if err != nil {
		return StartResult{}, err
	}
	recent, err := s.repo.CountRecentChallenges(ctx, id, s.now().Add(-s.otpRateWindow))
	if err != nil {
		return StartResult{}, err
	}
	if recent >= s.otpMaxRequests {
		return StartResult{}, apperrors.RateLimited("Too many codes requested. Please wait a few minutes and try again.", nil)
	}

	code, fixed := s.testLogin.CodeFor(id.Type, id.Value)
	if !fixed {
		code, err = sharedauth.GenerateNumericOTP(sharedauth.DefaultOTPLength)
		if err != nil {
			return StartResult{}, apperrors.Internal("A code could not be generated.", err)
		}
	}
	challengeID := uuid.NewString()
	challenge := models.OTPChallenge{
		ID:             challengeID,
		IdentifierType: id.Type,
		Identifier:     id.Value,
		OTPHash:        sharedauth.HashOTP(s.otpSecret, challengeID, id.Key(), code),
		ExpiresAt:      s.now().Add(s.otpTTL),
	}
	if err := s.repo.SaveChallenge(ctx, challenge); err != nil {
		return StartResult{}, err
	}
	if s.otpSender != nil && !fixed {
		if err := s.otpSender.SendLoginCode(ctx, id.Type, id.Value, code); err != nil {
			return StartResult{}, apperrors.Unavailable("Your code could not be sent. Please try again.", err)
		}
	}
	result := StartResult{ChallengeID: challengeID, ExpiresIn: int64(s.otpTTL.Seconds())}
	if s.otpDebug {
		result.DebugOTP = code
	}
	return result, nil
}

// ─── Verify ─────────────────────────────────────────────────────────────────

type VerifyInput struct {
	Phone       string
	Email       string
	OTP         string
	ChallengeID string
	DeviceID    *string
	UserAgent   string
	IPAddress   string
}

type TokenResult struct {
	AccessToken  string              `json:"access_token"`
	RefreshToken string              `json:"refresh_token"`
	TokenType    string              `json:"token_type"`
	ExpiresIn    int64               `json:"expires_in"`
	Driver       models.PublicDriver `json:"driver"`
	Enrollments  []EnrollmentView    `json:"enrollments"`
}

// Verify checks a sign-in code and opens a session. A new phone number or
// email creates the driver account. Every mode account already holding the
// same phone number or email (now proven to be the driver's) is linked.
func (s *Service) Verify(ctx context.Context, input VerifyInput) (TokenResult, error) {
	id, err := models.NormalizeIdentifier(input.Phone, input.Email)
	if err != nil {
		return TokenResult{}, err
	}
	if strings.TrimSpace(input.OTP) == "" || strings.TrimSpace(input.ChallengeID) == "" {
		return TokenResult{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "otp", Message: "Enter the code we sent you."},
		})
	}
	invalid := apperrors.Unauthorized("Invalid or expired code.", nil)

	if _, err := uuid.Parse(input.ChallengeID); err != nil {
		return TokenResult{}, invalid
	}
	challenge, err := s.repo.ChallengeByID(ctx, input.ChallengeID)
	if errors.Is(err, models.ErrNotFound) {
		return TokenResult{}, invalid
	}
	if err != nil {
		return TokenResult{}, err
	}
	if challenge.IdentifierType != id.Type || challenge.Identifier != id.Value ||
		challenge.ConsumedAt != nil || !s.now().Before(challenge.ExpiresAt) ||
		challenge.Attempts >= s.otpMaxAttempts {
		return TokenResult{}, invalid
	}
	if !sharedauth.VerifyOTP(s.otpSecret, challenge.ID, id.Key(), strings.TrimSpace(input.OTP), challenge.OTPHash) {
		_ = s.repo.RecordFailedAttempt(ctx, challenge.ID)
		return TokenResult{}, invalid
	}
	// One use only, even if the rest fails, so a captured code cannot be
	// replayed.
	won, err := s.repo.ConsumeChallenge(ctx, challenge.ID, s.otpMaxAttempts)
	if err != nil {
		return TokenResult{}, err
	}
	if !won {
		return TokenResult{}, invalid
	}

	driver, err := s.repo.DriverByIdentifier(ctx, s.repo.DB(), id)
	if errors.Is(err, models.ErrNotFound) {
		driver, err = s.repo.CreateDriver(ctx, s.repo.DB(), id)
	}
	if err != nil {
		return TokenResult{}, err
	}
	if !driver.CanSignIn() {
		return TokenResult{}, apperrors.Forbidden("This account cannot sign in. Contact support.", nil)
	}

	// Linking never blocks a sign-in: a mode that cannot answer now is
	// linked at the next sign-in, or by the backfill.
	s.linkByIdentifier(ctx, driver, id, models.LinkedBySignIn)
	if refreshed, err := s.repo.DriverByID(ctx, s.repo.DB(), driver.ID); err == nil {
		driver = refreshed
	}
	return s.openSession(ctx, driver, input.DeviceID, input.UserAgent, input.IPAddress)
}

func (s *Service) openSession(ctx context.Context, driver models.Driver, deviceID *string, userAgent, ip string) (TokenResult, error) {
	tx, err := s.repo.DB().BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return TokenResult{}, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	result, err := s.issueTokens(ctx, tx, driver, deviceID, userAgent, ip)
	if err != nil {
		return TokenResult{}, err
	}
	if err := tx.Commit(ctx); err != nil {
		return TokenResult{}, err
	}
	enrollments, err := s.EnrollmentViews(ctx, driver.ID, false)
	if err != nil {
		return TokenResult{}, err
	}
	result.Enrollments = enrollments
	return result, nil
}

func (s *Service) issueTokens(ctx context.Context, tx pgx.Tx, driver models.Driver, deviceID *string, userAgent, ip string) (TokenResult, error) {
	sessionID := uuid.NewString()
	secret, err := sharedauth.GenerateOpaqueToken(32)
	if err != nil {
		return TokenResult{}, apperrors.Internal("A session could not be created.", err)
	}
	// Opaque, prefixed by the session id so the session is found without
	// storing the token; only its HMAC is kept.
	refreshToken := sessionID + "." + secret
	if err := s.repo.CreateSession(ctx, tx, models.Session{
		ID:               sessionID,
		DriverID:         driver.ID,
		RefreshTokenHash: sharedauth.HashRefreshToken(s.refreshSecret, refreshToken),
		DeviceID:         deviceID,
		UserAgent:        userAgent,
		IPAddress:        ip,
		ExpiresAt:        s.now().Add(s.refreshTTL),
	}); err != nil {
		return TokenResult{}, err
	}
	accessToken, err := s.signer.Sign(sharedauth.Claims{
		Subject:   driver.ID,
		Role:      driverlink.TokenRole,
		Service:   driverlink.TokenService,
		SessionID: sessionID,
		Type:      sharedauth.TokenTypeAccess,
		ExpiresAt: s.now().Add(s.accessTTL).Unix(),
	})
	if err != nil {
		return TokenResult{}, apperrors.Internal("A session could not be created.", err)
	}
	return TokenResult{
		AccessToken:  accessToken,
		RefreshToken: refreshToken,
		TokenType:    "Bearer",
		ExpiresIn:    int64(s.accessTTL.Seconds()),
		Driver:       driver.Public(),
	}, nil
}

// ─── Refresh and sign-out ───────────────────────────────────────────────────

func sessionIDOf(refreshToken string) (string, bool) {
	sessionID, _, ok := strings.Cut(strings.TrimSpace(refreshToken), ".")
	if !ok {
		return "", false
	}
	if _, err := uuid.Parse(sessionID); err != nil {
		return "", false
	}
	return sessionID, true
}

var errSessionExpired = apperrors.Unauthorized("Your session has expired. Please sign in again.", nil)

type RefreshInput struct {
	RefreshToken string
	DeviceID     *string
	UserAgent    string
	IPAddress    string
}

// Refresh rotates a session: the presented one is revoked and a new pair is
// issued, so a leaked refresh token works at most once.
func (s *Service) Refresh(ctx context.Context, input RefreshInput) (TokenResult, error) {
	sessionID, ok := sessionIDOf(input.RefreshToken)
	if !ok {
		return TokenResult{}, errSessionExpired
	}
	tx, err := s.repo.DB().BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return TokenResult{}, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck

	session, err := s.repo.SessionForUpdate(ctx, tx, sessionID)
	if errors.Is(err, models.ErrNotFound) {
		return TokenResult{}, errSessionExpired
	}
	if err != nil {
		return TokenResult{}, err
	}
	hash := sharedauth.HashRefreshToken(s.refreshSecret, strings.TrimSpace(input.RefreshToken))
	if !session.IsActive(s.now()) || !hmac.Equal([]byte(hash), []byte(session.RefreshTokenHash)) {
		return TokenResult{}, errSessionExpired
	}
	driver, err := s.repo.DriverByID(ctx, tx, session.DriverID)
	if err != nil {
		return TokenResult{}, err
	}
	if !driver.CanSignIn() {
		return TokenResult{}, apperrors.Forbidden("This account cannot sign in. Contact support.", nil)
	}
	if err := s.repo.RevokeSession(ctx, tx, session.ID); err != nil {
		return TokenResult{}, err
	}
	deviceID := input.DeviceID
	if deviceID == nil {
		deviceID = session.DeviceID
	}
	result, err := s.issueTokens(ctx, tx, driver, deviceID, input.UserAgent, input.IPAddress)
	if err != nil {
		return TokenResult{}, err
	}
	if err := tx.Commit(ctx); err != nil {
		return TokenResult{}, err
	}
	s.forgetSession(ctx, session.ID)
	enrollments, err := s.EnrollmentViews(ctx, driver.ID, false)
	if err != nil {
		return TokenResult{}, err
	}
	result.Enrollments = enrollments
	return result, nil
}

// Logout revokes the session the refresh token belongs to. Mode tokens issued
// for it stop being handed out at once.
func (s *Service) Logout(ctx context.Context, refreshToken string) error {
	sessionID, ok := sessionIDOf(refreshToken)
	if !ok {
		return errSessionExpired
	}
	tx, err := s.repo.DB().BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	session, err := s.repo.SessionForUpdate(ctx, tx, sessionID)
	if errors.Is(err, models.ErrNotFound) {
		return errSessionExpired
	}
	if err != nil {
		return err
	}
	hash := sharedauth.HashRefreshToken(s.refreshSecret, strings.TrimSpace(refreshToken))
	if !session.IsActive(s.now()) || !hmac.Equal([]byte(hash), []byte(session.RefreshTokenHash)) {
		return errSessionExpired
	}
	if err := s.repo.RevokeSession(ctx, tx, session.ID); err != nil {
		return err
	}
	if err := tx.Commit(ctx); err != nil {
		return err
	}
	s.forgetSession(ctx, session.ID)
	return nil
}

func (s *Service) forgetSession(ctx context.Context, sessionID string) {
	s.liveMu.Lock()
	delete(s.liveSessions, sessionID)
	s.liveMu.Unlock()
	s.registry.Forget(context.WithoutCancel(ctx), sessionID)
}

// ─── Driver tokens ──────────────────────────────────────────────────────────

// Authenticate checks a driver access token: signature, expiry, role, and that
// its session is still live for an active driver.
func (s *Service) Authenticate(ctx context.Context, token string) (driverlink.Session, error) {
	claims, err := s.signer.Verify(token)
	if err != nil {
		if errors.Is(err, sharedauth.ErrExpiredToken) {
			return driverlink.Session{}, errSessionExpired
		}
		return driverlink.Session{}, apperrors.Unauthorized("Authentication is invalid. Please sign in again.", err)
	}
	if claims.Type != sharedauth.TokenTypeAccess || claims.Role != driverlink.TokenRole || claims.Service != driverlink.TokenService {
		return driverlink.Session{}, apperrors.Unauthorized("Authentication is invalid. Please sign in again.", nil)
	}
	if !s.sessionLive(ctx, claims.SessionID, claims.Subject) {
		return driverlink.Session{}, errSessionExpired
	}
	return driverlink.Session{
		DriverID:  claims.Subject,
		SessionID: claims.SessionID,
		ExpiresAt: time.Unix(claims.ExpiresAt, 0),
	}, nil
}

func (s *Service) sessionLive(ctx context.Context, sessionID, driverID string) bool {
	now := s.now()
	s.liveMu.Lock()
	entry, ok := s.liveSessions[sessionID]
	s.liveMu.Unlock()
	if ok && entry.driverID == driverID && now.Sub(entry.checkedAt) < liveSessionTTL {
		return true
	}
	live, err := s.repo.SessionLive(ctx, sessionID, driverID)
	if err != nil {
		s.log.Printf("driver session check failed: %v", err)
		return false
	}
	s.liveMu.Lock()
	defer s.liveMu.Unlock()
	if live {
		s.liveSessions[sessionID] = liveEntry{driverID: driverID, checkedAt: now}
	} else {
		delete(s.liveSessions, sessionID)
	}
	return live
}
