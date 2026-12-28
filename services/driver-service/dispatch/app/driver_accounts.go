package app

import (
	"context"
	"strings"

	authrepositories "cosmicforge/logistics/services/driver-service/dispatch/internal/features/auth/repositories"
	authusecases "cosmicforge/logistics/services/driver-service/dispatch/internal/features/auth/usecases"
	"cosmicforge/logistics/services/driver-service/dispatch/internal/features/availability"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
)

// dispatchDriverMode is bike delivery as the driver account sees it
// (driverlink.Mode).
type dispatchDriverMode struct {
	accounts *authrepositories.DriverAccounts
	auth     *authusecases.AuthUsecase
	// live is read directly: the availability service's GetStatus also
	// tidies the geo index, which a presence check must not do.
	live interface {
		GetStatus(ctx context.Context, providerID string) (availability.AvailabilityStatus, bool, error)
	}
}

var _ driverlink.Mode = dispatchDriverMode{}

func dispatchAccount(a authrepositories.DriverAccount) driverlink.Account {
	first, last, _ := strings.Cut(strings.TrimSpace(a.FullName), " ")
	return driverlink.Account{ProviderID: a.ID, Phone: a.Phone, Email: a.Email,
		FirstName: first, LastName: strings.TrimSpace(last), PhotoURL: a.PhotoURL}
}

func (m dispatchDriverMode) FindByPhone(ctx context.Context, phone string) (driverlink.Account, bool, error) {
	a, ok, err := m.accounts.ByPhone(ctx, phone)
	return dispatchAccount(a), ok, err
}

func (m dispatchDriverMode) FindByEmail(ctx context.Context, email string) (driverlink.Account, bool, error) {
	a, ok, err := m.accounts.ByEmail(ctx, email)
	return dispatchAccount(a), ok, err
}

func (m dispatchDriverMode) Enroll(ctx context.Context, phone, _ string) (driverlink.Account, error) {
	identity, err := m.auth.EnrollDriver(ctx, phone)
	if err != nil {
		return driverlink.Account{}, err
	}
	a, ok, err := m.accounts.ByPhone(ctx, identity.PhoneNumber)
	if err != nil {
		return driverlink.Account{}, err
	}
	if !ok {
		return driverlink.Account{ProviderID: identity.ID, Phone: identity.PhoneNumber}, nil
	}
	return dispatchAccount(a), nil
}

func (m dispatchDriverMode) Access(ctx context.Context, providerID, sessionID string) (driverlink.Access, error) {
	result, err := m.auth.DriverAccess(ctx, providerID, driverlink.ModeSessionID(sessionID, driverlink.Dispatch))
	if err != nil {
		return driverlink.Access{}, err
	}
	return driverlink.Access{Token: result.AccessToken, ExpiresAt: result.ExpiresAt, Extras: driverlink.ExtrasFrom(result.TokenResult)}, nil
}

func (m dispatchDriverMode) Presence(ctx context.Context, providerID string) (driverlink.Presence, error) {
	status, exists, err := m.live.GetStatus(ctx, providerID)
	if err != nil {
		return driverlink.Presence{}, err
	}
	active, err := m.accounts.HasActiveJob(ctx, providerID)
	if err != nil {
		return driverlink.Presence{}, err
	}
	online := exists && (status == availability.StatusOnline || status == availability.StatusBusy)
	return driverlink.Presence{Online: online, ActiveJob: active}, nil
}

func (m dispatchDriverMode) EndSession(ctx context.Context, sessionID string) error {
	return m.auth.EndDriverSession(ctx, driverlink.ModeSessionID(sessionID, driverlink.Dispatch))
}

func (m dispatchDriverMode) ListAccounts(ctx context.Context, afterID string, limit int) ([]driverlink.Account, error) {
	accounts, err := m.accounts.List(ctx, afterID, limit)
	if err != nil {
		return nil, err
	}
	out := make([]driverlink.Account, 0, len(accounts))
	for _, a := range accounts {
		out = append(out, dispatchAccount(a))
	}
	return out, nil
}
