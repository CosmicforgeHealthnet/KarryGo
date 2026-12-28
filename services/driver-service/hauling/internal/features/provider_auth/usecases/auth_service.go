package providerauthusecases

import (
	"context"
	"crypto/hmac"
	"errors"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"

	providerauthmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/models"
	providerauthrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
	"cosmicforge/logistics/shared/go/phonenumber"
	"cosmicforge/logistics/shared/go/providercompat"
)

const (
	ProviderRole    = "truck_provider"
	ProviderService = "hauling"

	// ServiceCategory is Hauling's Fleet service category. It is the value
	// Fleet keys serviceEligibility and completed-work on, and is distinct
	// from ProviderService above (the bearer-token service claim).
	ServiceCategory = "HAULING"
)

type AuthService struct {
	providers  providerauthrepositories.ProviderRepository
	sessions   providerauthrepositories.RefreshSessionRepository
	challenges providerauthrepositories.OTPChallengeRepository

	accessSigner    *sharedauth.TokenSigner
	otpSecret       []byte
	refreshSecret   []byte
	membership      providercompat.Reader
	corporate       providercompat.CorporateContextReader
	providerService string

	accessTokenTTL  time.Duration
	refreshTokenTTL time.Duration
	otpTTL          time.Duration
	otpRateWindow   time.Duration
	otpMaxRequests  int
	otpMaxAttempts  int
	otpDebug        bool
	testLogin       *sharedauth.TestLogin
	otpSender       OTPSender
	now             func() time.Time
}

type Options struct {
	Providers          providerauthrepositories.ProviderRepository
	Sessions           providerauthrepositories.RefreshSessionRepository
	Challenges         providerauthrepositories.OTPChallengeRepository
	AccessTokenSecret  []byte
	RefreshTokenSecret []byte
	OTPSecret          []byte
	AccessTokenTTL     time.Duration
	RefreshTokenTTL    time.Duration
	OTPTTL             time.Duration
	OTPRateWindow      time.Duration
	OTPMaxRequests     int
	OTPMaxAttempts     int
	OTPDebug           bool
	// TestLogin gives listed test numbers a fixed code (staging only).
	TestLogin        *sharedauth.TestLogin
	MembershipReader providercompat.Reader
	// CorporateContext reads Fleet's CANONICAL Section 7 corporate context.
	//
	// It is separate from MembershipReader on purpose: the legacy
	// membership-summary read stays for the unchanged login contract, while
	// every corporate decision uses the canonical typed context. Maintaining
	// two interpretations of "organization-managed" is exactly what HLG-002
	// forbids, so the canonical one is authoritative wherever both exist.
	CorporateContext providercompat.CorporateContextReader
	ProviderService  string
	// OTPSender delivers login codes. Nil keeps the old behaviour (codes
	// only reach the driver as debug codes).
	OTPSender OTPSender
}

// OTPSender delivers a login code to the identifier it was issued for.
type OTPSender interface {
	SendLoginCode(ctx context.Context, identifierType, identifier, code string) error
}

func NewAuthService(opts Options) *AuthService {
	return &AuthService{
		providers:       opts.Providers,
		sessions:        opts.Sessions,
		challenges:      opts.Challenges,
		accessSigner:    sharedauth.NewTokenSigner(opts.AccessTokenSecret),
		otpSecret:       opts.OTPSecret,
		refreshSecret:   opts.RefreshTokenSecret,
		membership:      opts.MembershipReader,
		corporate:       opts.CorporateContext,
		providerService: opts.ProviderService,
		accessTokenTTL:  opts.AccessTokenTTL,
		refreshTokenTTL: opts.RefreshTokenTTL,
		otpTTL:          opts.OTPTTL,
		otpRateWindow:   opts.OTPRateWindow,
		otpMaxRequests:  opts.OTPMaxRequests,
		otpMaxAttempts:  opts.OTPMaxAttempts,
		otpDebug:        opts.OTPDebug,
		testLogin:       opts.TestLogin,
		otpSender:       opts.OTPSender,
		now:             time.Now,
	}
}

// ─── Start Auth ───────────────────────────────────────────────────────────────

type StartAuthInput struct {
	Phone string
	Email string
}

type StartAuthResult struct {
	ChallengeID string `json:"challenge_id"`
	ExpiresIn   int64  `json:"expires_in"`
	DebugOTP    string `json:"debug_otp,omitempty"`
}

// loginCode is the fixed code for a listed test number (staging only),
// otherwise a fresh random one.
func (s *AuthService) loginCode(identifierType, value string) (string, error) {
	if code, ok := s.testLogin.CodeFor(identifierType, value); ok {
		return code, nil
	}
	return sharedauth.GenerateNumericOTP(sharedauth.DefaultOTPLength)
}

// deliveryRefusal says why a sign-in code could not reach the driver, or
// returns nil when it can: debug codes, a reserved staging test number, or an
// email with a configured sender. There is no SMS channel, so a phone code is
// otherwise never delivered; reporting success would leave the driver waiting
// for a code that cannot arrive.
func (s *AuthService) deliveryRefusal(identifierType, value string) error {
	if s.otpDebug {
		return nil
	}
	if _, ok := s.testLogin.CodeFor(identifierType, value); ok {
		return nil
	}
	if identifierType == "email" && s.otpSender != nil {
		return nil
	}
	if identifierType == "email" {
		return apperrors.Unavailable("Sign-in codes cannot be sent right now. Please try again later.", nil)
	}
	return apperrors.Unavailable("Sign-in codes cannot be sent to a phone number yet. Sign in with your email address.", nil)
}

func (s *AuthService) StartAuth(ctx context.Context, input StartAuthInput) (StartAuthResult, error) {
	phone := strings.TrimSpace(input.Phone)
	email := strings.ToLower(strings.TrimSpace(input.Email))

	if phone == "" && email == "" {
		return StartAuthResult{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "phone", Message: "Phone number or email address is required."},
		})
	}

	var identifierType, identifierValue, identifierKey string

	if phone != "" {
		normalized, err := phonenumber.NormalizeNigerianPhoneNumber(phone)
		if err != nil {
			return StartAuthResult{}, err
		}
		identifierType = "phone"
		identifierValue = normalized
		identifierKey = "phone:" + normalized
	} else {
		if !strings.Contains(email, "@") {
			return StartAuthResult{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
				{Field: "email", Message: "Email address is invalid."},
			})
		}
		identifierType = "email"
		identifierValue = email
		identifierKey = "email:" + email
	}

	if err := s.deliveryRefusal(identifierType, identifierValue); err != nil {
		return StartAuthResult{}, err
	}
	otp, err := s.loginCode(identifierType, identifierValue)
	if err != nil {
		return StartAuthResult{}, apperrors.Internal("OTP could not be generated.", err)
	}

	challengeID := uuid.NewString()
	challenge := providerauthmodels.OTPChallenge{
		ID:              challengeID,
		IdentifierType:  identifierType,
		IdentifierValue: identifierValue,
		OTPHash:         sharedauth.HashOTP(s.otpSecret, challengeID, identifierKey, otp),
		ExpiresAt:       s.now().Add(s.otpTTL),
	}

	if err := s.challenges.Save(ctx, challenge, s.otpTTL, s.otpRateWindow, s.otpMaxRequests); err != nil {
		return StartAuthResult{}, err
	}

	if s.otpSender != nil {
		if err := s.otpSender.SendLoginCode(ctx, identifierType, identifierValue, otp); err != nil {
			return StartAuthResult{}, apperrors.Unavailable("We could not send your code right now. Please try again.", err)
		}
	}

	result := StartAuthResult{
		ChallengeID: challengeID,
		ExpiresIn:   int64(s.otpTTL.Seconds()),
	}
	if s.otpDebug {
		result.DebugOTP = otp
	}
	return result, nil
}

// ─── Verify Auth ──────────────────────────────────────────────────────────────

type VerifyAuthInput struct {
	Phone       string
	Email       string
	OTP         string
	ChallengeID string
	DeviceID    *string
	UserAgent   string
	IPAddress   string
	// ReferralLinkCode and ReferralCode are an optional referral code from a
	// shared link or typed by the provider. They matter only when this
	// verification creates the account.
	ReferralLinkCode string
	ReferralCode     string
}

type TokenResult struct {
	AccessToken           string                            `json:"access_token"`
	RefreshToken          string                            `json:"refresh_token"`
	ExpiresIn             int64                             `json:"expires_in"`
	Provider              providerauthmodels.PublicProvider `json:"provider"`
	ProviderMode          string                            `json:"providerMode,omitempty"`
	Organization          *providercompat.Organization      `json:"organization,omitempty"`
	Membership            *providercompat.Membership        `json:"membership,omitempty"`
	AssignmentPolicy      *providercompat.AssignmentPolicy  `json:"assignmentPolicy,omitempty"`
	FieldVisibilityPolicy string                            `json:"fieldVisibilityPolicy,omitempty"`

	// CorporateContext and FinancialVisibilityPolicy are Fleet's canonical
	// Section 7 answer, enriched onto the session so the provider app renders
	// the right surface without inferring it. They are additive: an
	// independent provider's login contract is byte-for-byte unchanged.
	CorporateContext          *providercompat.CorporateContext          `json:"corporateContext,omitempty"`
	FinancialVisibilityPolicy *providercompat.FinancialVisibilityPolicy `json:"financialVisibilityPolicy,omitempty"`
}

func (s *AuthService) VerifyAuth(ctx context.Context, input VerifyAuthInput) (TokenResult, error) {
	phone := strings.TrimSpace(input.Phone)
	email := strings.ToLower(strings.TrimSpace(input.Email))

	if phone == "" && email == "" {
		return TokenResult{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "phone", Message: "Phone number or email address is required."},
		})
	}
	if input.OTP == "" {
		return TokenResult{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "otp", Message: "Verification code is required."},
		})
	}

	var identifierKey string
	var normalized string

	if phone != "" {
		var err error
		normalized, err = phonenumber.NormalizeNigerianPhoneNumber(phone)
		if err != nil {
			return TokenResult{}, err
		}
		identifierKey = "phone:" + normalized
	} else {
		identifierKey = "email:" + email
	}

	challenge, ok, err := s.challenges.Get(ctx, identifierKey)
	if err != nil {
		return TokenResult{}, err
	}
	if !ok {
		return TokenResult{}, apperrors.Unauthorized("Invalid or expired verification code.", nil)
	}

	if err := providerauthmodels.VerifyOTPChallenge(s.otpSecret, challenge, input.ChallengeID, input.OTP, s.otpMaxAttempts, s.now()); err != nil {
		_ = s.challenges.RecordFailedAttempt(ctx, challenge, time.Until(challenge.ExpiresAt))
		return TokenResult{}, err
	}

	_ = s.challenges.Delete(ctx, identifierKey)

	signup := providerauthmodels.Signup{LinkCode: input.ReferralLinkCode, TypedCode: input.ReferralCode}
	if input.DeviceID != nil {
		signup.DeviceID = *input.DeviceID
	}
	var provider providerauthmodels.Provider
	if phone != "" {
		provider, err = s.providers.UpsertByPhone(ctx, normalized, signup)
	} else {
		provider, err = s.providers.UpsertByEmail(ctx, email, signup)
	}
	if err != nil {
		return TokenResult{}, err
	}

	return s.createSessionTokens(ctx, provider, input.DeviceID, input.UserAgent, input.IPAddress)
}

// ─── Refresh ──────────────────────────────────────────────────────────────────

type RefreshInput struct {
	RefreshToken string
	DeviceID     *string
	UserAgent    string
	IPAddress    string
}

func (s *AuthService) Refresh(ctx context.Context, input RefreshInput) (TokenResult, error) {
	sessionID, err := parseRefreshSessionID(input.RefreshToken)
	if err != nil {
		return TokenResult{}, err
	}

	existing, err := s.sessions.GetByID(ctx, sessionID)
	if err != nil {
		return TokenResult{}, err
	}
	if !existing.IsActive(s.now()) {
		return TokenResult{}, apperrors.Unauthorized("Your session has expired. Please sign in again.", nil)
	}

	tokenHash := sharedauth.HashRefreshToken(s.refreshSecret, input.RefreshToken)
	if !hmac.Equal([]byte(tokenHash), []byte(existing.RefreshTokenHash)) {
		return TokenResult{}, apperrors.Unauthorized("Your session has expired. Please sign in again.", nil)
	}

	provider, err := s.providers.GetByID(ctx, existing.ProviderID)
	if err != nil {
		return TokenResult{}, err
	}
	if err := s.sessions.Revoke(ctx, existing.ID); err != nil {
		return TokenResult{}, err
	}
	return s.createSessionTokens(ctx, provider, input.DeviceID, input.UserAgent, input.IPAddress)
}

// ─── Logout ───────────────────────────────────────────────────────────────────

func (s *AuthService) Logout(ctx context.Context, refreshToken string) error {
	sessionID, err := parseRefreshSessionID(refreshToken)
	if err != nil {
		return err
	}
	existing, err := s.sessions.GetByID(ctx, sessionID)
	if err != nil {
		return err
	}
	if !existing.IsActive(s.now()) {
		return apperrors.Unauthorized("Your session has expired. Please sign in again.", nil)
	}
	tokenHash := sharedauth.HashRefreshToken(s.refreshSecret, refreshToken)
	if !hmac.Equal([]byte(tokenHash), []byte(existing.RefreshTokenHash)) {
		return apperrors.Unauthorized("Your session has expired. Please sign in again.", nil)
	}
	return s.sessions.Revoke(ctx, sessionID)
}

// ─── Change Phone ───────────────────────────────────────────────────────────
// Reuses the OTP infrastructure: an OTP is sent to the new phone, then verified
// before the provider's phone is updated. Bearer-protected (provider identified
// by the access token, not the OTP).

func (s *AuthService) ChangePhoneStart(ctx context.Context, providerID, newPhone string) (StartAuthResult, error) {
	normalized, err := phonenumber.NormalizeNigerianPhoneNumber(strings.TrimSpace(newPhone))
	if err != nil {
		return StartAuthResult{}, err
	}

	otp, err := sharedauth.GenerateNumericOTP(sharedauth.DefaultOTPLength)
	if err != nil {
		return StartAuthResult{}, apperrors.Internal("OTP could not be generated.", err)
	}

	identifierKey := "phone:" + normalized
	challengeID := uuid.NewString()
	challenge := providerauthmodels.OTPChallenge{
		ID:              challengeID,
		IdentifierType:  "phone",
		IdentifierValue: normalized,
		OTPHash:         sharedauth.HashOTP(s.otpSecret, challengeID, identifierKey, otp),
		ExpiresAt:       s.now().Add(s.otpTTL),
	}
	if err := s.challenges.Save(ctx, challenge, s.otpTTL, s.otpRateWindow, s.otpMaxRequests); err != nil {
		return StartAuthResult{}, err
	}

	result := StartAuthResult{
		ChallengeID: challengeID,
		ExpiresIn:   int64(s.otpTTL.Seconds()),
	}
	if s.otpDebug {
		result.DebugOTP = otp
	}
	return result, nil
}

func (s *AuthService) ChangePhoneVerify(ctx context.Context, providerID, newPhone, otp, challengeID string) (providerauthmodels.PublicProvider, error) {
	normalized, err := phonenumber.NormalizeNigerianPhoneNumber(strings.TrimSpace(newPhone))
	if err != nil {
		return providerauthmodels.PublicProvider{}, err
	}
	if otp == "" {
		return providerauthmodels.PublicProvider{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "otp", Message: "Verification code is required."},
		})
	}

	identifierKey := "phone:" + normalized
	challenge, ok, err := s.challenges.Get(ctx, identifierKey)
	if err != nil {
		return providerauthmodels.PublicProvider{}, err
	}
	if !ok {
		return providerauthmodels.PublicProvider{}, apperrors.Unauthorized("Invalid or expired verification code.", nil)
	}
	if err := providerauthmodels.VerifyOTPChallenge(s.otpSecret, challenge, challengeID, otp, s.otpMaxAttempts, s.now()); err != nil {
		_ = s.challenges.RecordFailedAttempt(ctx, challenge, time.Until(challenge.ExpiresAt))
		return providerauthmodels.PublicProvider{}, err
	}
	_ = s.challenges.Delete(ctx, identifierKey)

	provider, err := s.providers.UpdatePhone(ctx, providerID, normalized)
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			return providerauthmodels.PublicProvider{}, apperrors.Validation("This phone number is already in use.", []apperrors.FieldViolation{
				{Field: "phone", Message: "This phone number is already in use."},
			})
		}
		return providerauthmodels.PublicProvider{}, err
	}
	return provider.Public(), nil
}

func (s *AuthService) Me(ctx context.Context, providerID string) (providerauthmodels.PublicProvider, error) {
	p, err := s.providers.GetByID(ctx, providerID)
	if err != nil {
		return providerauthmodels.PublicProvider{}, err
	}
	return p.Public(), nil
}

func (s *AuthService) AccessSigner() *sharedauth.TokenSigner {
	return s.accessSigner
}

// ─── helpers ──────────────────────────────────────────────────────────────────

// fleetContext is what Fleet says about a driver at sign-in.
type fleetContext struct {
	compatibility providercompat.Summary
	canonical     *providercompat.CorporateContext
}

// readFleetContext reads the membership summary and the canonical corporate
// context. Either read failing fails the sign-in.
func (s *AuthService) readFleetContext(ctx context.Context, providerID string) (fleetContext, error) {
	var out fleetContext
	if s.membership != nil {
		var err error
		out.compatibility, err = s.membership.ReadMembershipSummary(ctx, s.providerService, providerID)
		if err != nil {
			return out, apperrors.Unavailable("Organization membership could not be verified. Please try again.", err)
		}
	}

	// HLG-002: Fleet's canonical corporate context, read alongside the legacy
	// summary. A read failure fails the login rather than silently issuing a
	// session with no corporate answer -- a managed driver whose context could
	// not be established must not be handed an independent-looking session.
	if s.corporate != nil {
		context, err := s.corporate.ReadCorporateContext(ctx, ServiceCategory, providerID)
		if err != nil {
			return out, apperrors.Unavailable("Fleet corporate context could not be verified. Please try again.", err)
		}
		if context.IsManagedProvider {
			out.canonical = &context
		}
	}
	return out, nil
}

// apply adds the Fleet answer to a sign-in result.
func (f fleetContext) apply(s *AuthService, result *TokenResult) {
	if s.membership != nil {
		result.ProviderMode = f.compatibility.ProviderMode
		result.Organization = f.compatibility.Organization
		result.Membership = f.compatibility.Membership
		result.AssignmentPolicy = f.compatibility.AssignmentPolicy
		result.FieldVisibilityPolicy = f.compatibility.FieldVisibilityPolicy
	}
	if f.canonical != nil {
		// The canonical context is authoritative where both are present, so a
		// deployment running only the canonical read still reports the right
		// provider mode.
		result.ProviderMode = providercompat.ModeOrganizationManaged
		result.CorporateContext = f.canonical
		result.FinancialVisibilityPolicy = &f.canonical.FinancialVisibilityPolicy
	}
}

func (s *AuthService) createSessionTokens(ctx context.Context, provider providerauthmodels.Provider, deviceID *string, userAgent, ipAddress string) (TokenResult, error) {
	fleet, err := s.readFleetContext(ctx, provider.ID)
	if err != nil {
		return TokenResult{}, err
	}

	sessionID := uuid.NewString()
	secret, err := sharedauth.GenerateOpaqueToken(32)
	if err != nil {
		return TokenResult{}, apperrors.Internal("Refresh token could not be generated.", err)
	}
	refreshToken := sessionID + "." + secret
	expiresAt := s.now().Add(s.refreshTokenTTL)

	session := providerauthmodels.RefreshSession{
		ID:               sessionID,
		ProviderID:       provider.ID,
		RefreshTokenHash: sharedauth.HashRefreshToken(s.refreshSecret, refreshToken),
		DeviceID:         deviceID,
		UserAgent:        userAgent,
		IPAddress:        ipAddress,
		ExpiresAt:        expiresAt,
	}
	if err := s.sessions.Create(ctx, session); err != nil {
		return TokenResult{}, err
	}

	accessExpiresAt := s.now().Add(s.accessTokenTTL)
	accessToken, err := s.accessSigner.Sign(sharedauth.Claims{
		Subject:   provider.ID,
		Role:      ProviderRole,
		Service:   ProviderService,
		SessionID: sessionID,
		Type:      sharedauth.TokenTypeAccess,
		ExpiresAt: accessExpiresAt.Unix(),
	})
	if err != nil {
		return TokenResult{}, apperrors.Internal("Access token could not be generated.", err)
	}

	result := TokenResult{
		AccessToken:  accessToken,
		RefreshToken: refreshToken,
		ExpiresIn:    int64(s.accessTokenTTL.Seconds()),
		Provider:     provider.Public(),
	}
	fleet.apply(s, &result)
	return result, nil
}

func parseRefreshSessionID(refreshToken string) (string, error) {
	idx := strings.IndexByte(refreshToken, '.')
	if idx <= 0 {
		return "", apperrors.Unauthorized("Your session has expired. Please sign in again.", nil)
	}
	return refreshToken[:idx], nil
}
