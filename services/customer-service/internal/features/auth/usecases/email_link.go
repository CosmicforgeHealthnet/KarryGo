package authusecases

import (
	"context"
	"log"
	"strings"
	"time"

	"github.com/google/uuid"

	authclients "cosmicforge/logistics/services/customer-service/internal/features/auth/clients"
	authmodels "cosmicforge/logistics/services/customer-service/internal/features/auth/models"
	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
	profilerepositories "cosmicforge/logistics/services/customer-service/internal/features/profile/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
	sharedauth "cosmicforge/logistics/shared/go/auth"
)

// Auth event types recorded when a signed-in customer verifies an email.
const (
	EventEmailLinked  = "email_linked"
	EventEmailChanged = "email_changed"
)

// identifierTypeEmailLink namespaces email-link challenges away from login
// challenges. The challenge key carries the customer id as well as the email,
// so a code issued to one customer can never be redeemed by another, and an
// email-link code can never be used to sign in.
const identifierTypeEmailLink = "email_link"

// EmailLinkStore persists a verified email on a customer.
type EmailLinkStore interface {
	EmailOwnerID(ctx context.Context, email string) (string, bool, error)
	// LinkEmail sets the email and records eventType atomically. It returns
	// a Conflict when another customer already owns the email.
	LinkEmail(ctx context.Context, customerID, email, eventType, ipAddress, userAgent string) (profilemodels.Customer, error)
}

type StartEmailLinkInput struct {
	CustomerID string
	Email      string
}

type StartEmailLinkResult struct {
	ChallengeID string    `json:"challenge_id"`
	ExpiresAt   time.Time `json:"expires_at"`
	ExpiresIn   int64     `json:"expires_in"`
	DebugOTP    string    `json:"debug_otp,omitempty"`
}

type VerifyEmailLinkInput struct {
	CustomerID  string
	Email       string
	ChallengeID string
	OTP         string
	IPAddress   string
	UserAgent   string
}

func emailLinkIdentifier(customerID, email string) authmodels.AuthIdentifier {
	return authmodels.AuthIdentifier{Type: identifierTypeEmailLink, Value: customerID + ":" + email}
}

// normalizeLinkEmail trims, lowercases and validates an email using the same
// rules as email login.
func normalizeLinkEmail(email string) (string, error) {
	if strings.TrimSpace(email) == "" {
		return "", apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "email", Message: "Email address is required."},
		})
	}
	identifier, err := authmodels.NormalizeAuthIdentifier("", email)
	if err != nil {
		return "", err
	}
	return identifier.Value, nil
}

func invalidLinkCode() error {
	return apperrors.Validation("Check your details.", []apperrors.FieldViolation{
		{Field: "otp", Message: "This code is invalid or has expired. Request a new one."},
	})
}

// StartEmailLink sends a verification code to an email the signed-in
// customer wants on their account. It reuses the login OTP machinery: the
// same code generation, hashing, challenge store, rate limits and sender.
func (s *AuthService) StartEmailLink(ctx context.Context, input StartEmailLinkInput) (StartEmailLinkResult, error) {
	if s.emailLinks == nil {
		return StartEmailLinkResult{}, apperrors.Unavailable("Adding an email is temporarily unavailable.", nil)
	}
	email, err := normalizeLinkEmail(input.Email)
	if err != nil {
		return StartEmailLinkResult{}, err
	}

	customer, err := s.customers.GetByID(ctx, input.CustomerID)
	if err != nil {
		return StartEmailLinkResult{}, err
	}
	if customer.Email == email {
		return StartEmailLinkResult{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "email", Message: "This is already the email on your account."},
		})
	}
	ownerID, owned, err := s.emailLinks.EmailOwnerID(ctx, email)
	if err != nil {
		return StartEmailLinkResult{}, apperrors.Unavailable("Adding an email is temporarily unavailable.", err)
	}
	if owned && ownerID != input.CustomerID {
		return StartEmailLinkResult{}, apperrors.Conflict(profilerepositories.EmailInUseMessage, nil)
	}

	otp, err := sharedauth.GenerateNumericOTP(sharedauth.DefaultOTPLength)
	if err != nil {
		return StartEmailLinkResult{}, apperrors.Internal("OTP could not be generated.", err)
	}
	identifier := emailLinkIdentifier(input.CustomerID, email)
	challengeID := uuid.NewString()
	expiresAt := s.now().Add(s.otpTTL)
	challenge := authmodels.OTPChallenge{
		ID:              challengeID,
		IdentifierType:  identifier.Type,
		IdentifierValue: identifier.Value,
		OTPHash:         sharedauth.HashOTP(s.otpSecret, challengeID, identifier.Key(), otp),
		ExpiresAt:       expiresAt,
	}
	if err := s.challenges.Save(ctx, challenge, s.otpTTL, s.otpRateWindow, s.otpMaxRequests); err != nil {
		return StartEmailLinkResult{}, err
	}
	if s.otpSender != nil {
		destination := authclients.OTPDestination{Type: authmodels.IdentifierTypeEmail, Value: email}
		if err := s.otpSender.SendOTP(ctx, destination, otp); err != nil {
			if !s.otpDebug {
				return StartEmailLinkResult{}, apperrors.Unavailable("We could not send the code right now. Please try again.", err)
			}
			// Debug mode returns the code in the response, so local testing
			// works without a reachable email provider.
			log.Printf("customer_email_link_otp delivery_failed=true debug=true error=%v", err)
		}
	}

	result := StartEmailLinkResult{
		ChallengeID: challengeID,
		ExpiresAt:   expiresAt.UTC(),
		ExpiresIn:   int64(s.otpTTL.Seconds()),
	}
	if s.otpDebug {
		result.DebugOTP = otp
	}
	return result, nil
}

// VerifyEmailLink checks the code and sets the email on the customer. Wrong
// or expired codes are validation errors, never 401s: the caller is already
// signed in and must not be treated as logged out.
func (s *AuthService) VerifyEmailLink(ctx context.Context, input VerifyEmailLinkInput) (profilemodels.PublicCustomer, error) {
	if s.emailLinks == nil {
		return profilemodels.PublicCustomer{}, apperrors.Unavailable("Adding an email is temporarily unavailable.", nil)
	}
	email, err := normalizeLinkEmail(input.Email)
	if err != nil {
		return profilemodels.PublicCustomer{}, err
	}
	code := strings.TrimSpace(input.OTP)
	if code == "" {
		return profilemodels.PublicCustomer{}, apperrors.Validation("Check your details.", []apperrors.FieldViolation{
			{Field: "otp", Message: "Verification code is required."},
		})
	}

	identifier := emailLinkIdentifier(input.CustomerID, email)
	challenge, ok, err := s.challenges.Get(ctx, identifier)
	if err != nil {
		return profilemodels.PublicCustomer{}, err
	}
	if !ok {
		return profilemodels.PublicCustomer{}, invalidLinkCode()
	}
	if err := authmodels.VerifyOTPChallenge(s.otpSecret, challenge, input.ChallengeID, code, s.otpMaxAttempts, s.now()); err != nil {
		_ = s.challenges.RecordFailedAttempt(ctx, challenge, challenge.ExpiresAt.Sub(s.now()))
		return profilemodels.PublicCustomer{}, invalidLinkCode()
	}

	current, err := s.customers.GetByID(ctx, input.CustomerID)
	if err != nil {
		return profilemodels.PublicCustomer{}, err
	}
	eventType := EventEmailLinked
	if current.Email != "" {
		eventType = EventEmailChanged
	}
	updated, err := s.emailLinks.LinkEmail(ctx, input.CustomerID, email, eventType, input.IPAddress, input.UserAgent)
	if err != nil {
		return profilemodels.PublicCustomer{}, err
	}
	_ = s.challenges.Delete(ctx, identifier)
	return updated.Public(), nil
}
