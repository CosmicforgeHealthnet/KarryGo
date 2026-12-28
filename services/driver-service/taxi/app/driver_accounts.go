package app

import (
	"context"

	"cosmicforge/logistics/services/driver-service/internal/driverlink"
	providerauthmodels "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/models"
	providerauthrepositories "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/repositories"
	providerauthusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_auth/usecases"
	availabilityusecases "cosmicforge/logistics/services/driver-service/taxi/internal/features/provider_availability/usecases"
)

// taxiDriverMode is taxi as the driver account sees it (driverlink.Mode).
type taxiDriverMode struct {
	accounts     *providerauthrepositories.DriverAccounts
	auth         *providerauthusecases.AuthService
	availability *availabilityusecases.AvailabilityService
}

var _ driverlink.Mode = taxiDriverMode{}

func taxiAccount(p providerauthmodels.Provider) driverlink.Account {
	a := driverlink.Account{ProviderID: p.ID, Phone: p.Phone, Email: p.Email, FirstName: p.FirstName, LastName: p.LastName}
	if p.ProfilePhotoURL != nil {
		a.PhotoURL = *p.ProfilePhotoURL
	}
	return a
}

func (m taxiDriverMode) FindByPhone(ctx context.Context, phone string) (driverlink.Account, bool, error) {
	p, ok, err := m.accounts.ByPhone(ctx, phone)
	return taxiAccount(p), ok, err
}

func (m taxiDriverMode) FindByEmail(ctx context.Context, email string) (driverlink.Account, bool, error) {
	p, ok, err := m.accounts.ByEmail(ctx, email)
	return taxiAccount(p), ok, err
}

func (m taxiDriverMode) Enroll(ctx context.Context, phone, email string) (driverlink.Account, error) {
	p, err := m.auth.EnrollDriver(ctx, phone, email)
	return taxiAccount(p), err
}

func (m taxiDriverMode) Access(ctx context.Context, providerID, sessionID string) (driverlink.Access, error) {
	result, err := m.auth.DriverAccess(ctx, providerID, driverlink.ModeSessionID(sessionID, driverlink.Taxi))
	if err != nil {
		return driverlink.Access{}, err
	}
	return driverlink.Access{Token: result.AccessToken, ExpiresAt: result.ExpiresAt, Extras: driverlink.ExtrasFrom(result.TokenResult)}, nil
}

func (m taxiDriverMode) Presence(ctx context.Context, providerID string) (driverlink.Presence, error) {
	state, err := m.availability.GetAvailability(ctx, providerID)
	if err != nil {
		return driverlink.Presence{}, err
	}
	active, err := m.accounts.HasActiveJob(ctx, providerID)
	if err != nil {
		return driverlink.Presence{}, err
	}
	return driverlink.Presence{Online: state.Online, ActiveJob: active}, nil
}

func (m taxiDriverMode) EndSession(ctx context.Context, sessionID string) error {
	return m.auth.EndDriverSession(ctx, driverlink.ModeSessionID(sessionID, driverlink.Taxi))
}

func (m taxiDriverMode) ListAccounts(ctx context.Context, afterID string, limit int) ([]driverlink.Account, error) {
	providers, err := m.accounts.List(ctx, afterID, limit)
	if err != nil {
		return nil, err
	}
	out := make([]driverlink.Account, 0, len(providers))
	for _, p := range providers {
		out = append(out, taxiAccount(p))
	}
	return out, nil
}
