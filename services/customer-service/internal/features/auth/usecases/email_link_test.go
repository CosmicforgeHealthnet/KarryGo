package authusecases

import (
	"context"
	"errors"
	"testing"
	"time"

	authclients "cosmicforge/logistics/services/customer-service/internal/features/auth/clients"
	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
	profilerepositories "cosmicforge/logistics/services/customer-service/internal/features/profile/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
)

type fakeEmailLinks struct {
	customers *fakeCustomerRepository
	events    []string
}

func (f *fakeEmailLinks) EmailOwnerID(ctx context.Context, email string) (string, bool, error) {
	for id, customer := range f.customers.byID {
		if customer.Email == email {
			return id, true, nil
		}
	}
	return "", false, nil
}

func (f *fakeEmailLinks) LinkEmail(ctx context.Context, customerID, email, eventType, ipAddress, userAgent string) (profilemodels.Customer, error) {
	if owner, ok, _ := f.EmailOwnerID(ctx, email); ok && owner != customerID {
		return profilemodels.Customer{}, apperrors.Conflict(profilerepositories.EmailInUseMessage, nil)
	}
	customer, ok := f.customers.byID[customerID]
	if !ok {
		return profilemodels.Customer{}, apperrors.NotFound("Customer could not be found.", nil)
	}
	customer.Email = email
	f.customers.byID[customerID] = customer
	f.events = append(f.events, eventType)
	return customer, nil
}

type failingOTPSender struct{ sent int }

func (s *failingOTPSender) SendOTP(ctx context.Context, destination authclients.OTPDestination, otp string) error {
	s.sent++
	return errors.New("smtp down")
}

func newEmailLinkService(t *testing.T) (*AuthService, *fakeCustomerRepository, *fakeEmailLinks, *fakeChallengeStore) {
	t.Helper()
	customers := newFakeCustomerRepository()
	challenges := newFakeChallengeStore()
	service := newTestService(customers, newFakeSessionRepository(), challenges)
	links := &fakeEmailLinks{customers: customers}
	service.emailLinks = links
	if _, err := customers.UpsertByPhone(context.Background(), "+2348012345678", profilemodels.Signup{}); err != nil {
		t.Fatalf("seed customer: %v", err)
	}
	return service, customers, links, challenges
}

func assertCode(t *testing.T, err error, code apperrors.Code) {
	t.Helper()
	var appErr *apperrors.Error
	if !errors.As(err, &appErr) || appErr.Code != code {
		t.Fatalf("expected %s, got %v", code, err)
	}
}

func TestEmailLinkAddsVerifiedEmail(t *testing.T) {
	ctx := context.Background()
	service, customers, links, challenges := newEmailLinkService(t)

	start, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "  Ada@Example.COM "})
	if err != nil {
		t.Fatalf("StartEmailLink() error = %v", err)
	}
	if start.ChallengeID == "" || start.DebugOTP == "" || start.ExpiresAt.IsZero() {
		t.Fatalf("unexpected start result %+v", start)
	}
	if _, ok := challenges.challenges["email_link:customer-1:ada@example.com"]; !ok {
		t.Fatalf("expected a namespaced challenge, got %v", challenges.challenges)
	}

	updated, err := service.VerifyEmailLink(ctx, VerifyEmailLinkInput{
		CustomerID: "customer-1", Email: "ada@example.com", ChallengeID: start.ChallengeID, OTP: start.DebugOTP,
	})
	if err != nil {
		t.Fatalf("VerifyEmailLink() error = %v", err)
	}
	if updated.Email != "ada@example.com" || updated.Phone != "+2348012345678" {
		t.Fatalf("unexpected customer %+v", updated)
	}
	if customers.byID["customer-1"].Email != "ada@example.com" {
		t.Fatal("email was not stored")
	}
	if len(links.events) != 1 || links.events[0] != EventEmailLinked {
		t.Fatalf("expected one email_linked event, got %v", links.events)
	}
	if len(challenges.challenges) != 0 {
		t.Fatal("expected the challenge to be consumed")
	}

	// A second change records email_changed.
	start, err = service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "new@example.com"})
	if err != nil {
		t.Fatalf("StartEmailLink(change) error = %v", err)
	}
	if _, err := service.VerifyEmailLink(ctx, VerifyEmailLinkInput{
		CustomerID: "customer-1", Email: "new@example.com", ChallengeID: start.ChallengeID, OTP: start.DebugOTP,
	}); err != nil {
		t.Fatalf("VerifyEmailLink(change) error = %v", err)
	}
	if links.events[1] != EventEmailChanged {
		t.Fatalf("expected email_changed, got %v", links.events)
	}
}

func TestEmailLinkRejectsEmailOwnedByAnotherCustomer(t *testing.T) {
	service, customers, _, _ := newEmailLinkService(t)
	customers.byID["customer-2"] = profilemodels.Customer{ID: "customer-2", Email: "taken@example.com"}

	_, err := service.StartEmailLink(context.Background(), StartEmailLinkInput{CustomerID: "customer-1", Email: "Taken@Example.com"})
	assertCode(t, err, apperrors.CodeConflict)
}

func TestEmailLinkRejectsInvalidEmailAndCurrentEmail(t *testing.T) {
	ctx := context.Background()
	service, customers, _, _ := newEmailLinkService(t)

	for _, email := range []string{"", "not-an-email"} {
		_, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: email})
		assertCode(t, err, apperrors.CodeValidationFailed)
	}

	customer := customers.byID["customer-1"]
	customer.Email = "ada@example.com"
	customers.byID["customer-1"] = customer
	_, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "ADA@example.com"})
	assertCode(t, err, apperrors.CodeValidationFailed)
}

func TestEmailLinkWrongOrExpiredCodeIsValidationError(t *testing.T) {
	ctx := context.Background()
	service, customers, _, challenges := newEmailLinkService(t)

	start, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "ada@example.com"})
	if err != nil {
		t.Fatalf("StartEmailLink() error = %v", err)
	}
	wrong := "000000"
	if start.DebugOTP == wrong {
		wrong = "111111"
	}
	_, err = service.VerifyEmailLink(ctx, VerifyEmailLinkInput{
		CustomerID: "customer-1", Email: "ada@example.com", ChallengeID: start.ChallengeID, OTP: wrong,
	})
	assertCode(t, err, apperrors.CodeValidationFailed)
	if challenges.challenges["email_link:customer-1:ada@example.com"].Attempts != 1 {
		t.Fatal("expected the failed attempt to be recorded")
	}

	// Another customer cannot redeem this customer's code.
	_, err = service.VerifyEmailLink(ctx, VerifyEmailLinkInput{
		CustomerID: "customer-2", Email: "ada@example.com", ChallengeID: start.ChallengeID, OTP: start.DebugOTP,
	})
	assertCode(t, err, apperrors.CodeValidationFailed)

	// Expired.
	later := service.now().Add(time.Hour)
	service.now = func() time.Time { return later }
	_, err = service.VerifyEmailLink(ctx, VerifyEmailLinkInput{
		CustomerID: "customer-1", Email: "ada@example.com", ChallengeID: start.ChallengeID, OTP: start.DebugOTP,
	})
	assertCode(t, err, apperrors.CodeValidationFailed)
	if customers.byID["customer-1"].Email != "" {
		t.Fatal("email must not be set by a failed verification")
	}

	_, err = service.VerifyEmailLink(ctx, VerifyEmailLinkInput{CustomerID: "customer-1", Email: "ada@example.com"})
	assertCode(t, err, apperrors.CodeValidationFailed)
}

func TestEmailLinkCodeCannotSignIn(t *testing.T) {
	ctx := context.Background()
	service, _, _, _ := newEmailLinkService(t)
	start, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "ada@example.com"})
	if err != nil {
		t.Fatalf("StartEmailLink() error = %v", err)
	}
	if _, err := service.VerifyAuth(ctx, VerifyAuthInput{Email: "ada@example.com", ChallengeID: start.ChallengeID, OTP: start.DebugOTP}); err == nil {
		t.Fatal("an email-link code must not complete a login")
	}
}

func TestEmailLinkDeliveryFailure(t *testing.T) {
	ctx := context.Background()
	service, _, _, _ := newEmailLinkService(t)
	sender := &failingOTPSender{}
	service.otpSender = sender

	start, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "ada@example.com"})
	if err != nil || start.DebugOTP == "" {
		t.Fatalf("debug mode must return the code when delivery fails, got %+v err=%v", start, err)
	}
	if sender.sent != 1 {
		t.Fatalf("expected one delivery attempt, got %d", sender.sent)
	}

	service.otpDebug = false
	_, err = service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "other@example.com"})
	assertCode(t, err, apperrors.CodeUnavailable)
}

func TestEmailLinkRateLimited(t *testing.T) {
	ctx := context.Background()
	service, _, _, _ := newEmailLinkService(t)
	for i := 0; i < 5; i++ {
		if _, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "ada@example.com"}); err != nil {
			t.Fatalf("StartEmailLink(%d) error = %v", i, err)
		}
	}
	_, err := service.StartEmailLink(ctx, StartEmailLinkInput{CustomerID: "customer-1", Email: "ada@example.com"})
	assertCode(t, err, apperrors.CodeRateLimited)
}
