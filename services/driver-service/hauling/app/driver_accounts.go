package app

import (
	"context"

	providerauthmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/models"
	providerauthrepositories "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/repositories"
	providerauthusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_auth/usecases"
	availabilityusecases "cosmicforge/logistics/services/driver-service/hauling/internal/features/provider_availability/usecases"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
)

// haulingDriverMode is hauling as the driver account sees it (driverlink.Mode).
type haulingDriverMode struct {
	accounts     *providerauthrepositories.DriverAccounts
	auth         *providerauthusecases.AuthService
	availability *availabilityusecases.AvailabilityService
}

var _ driverlink.Mode = haulingDriverMode{}

func haulingAccount(p providerauthmodels.Provider) driverlink.Account {
	a := driverlink.Account{ProviderID: p.ID, Phone: p.Phone, Email: p.Email, FirstName: p.FirstName, LastName: p.LastName}
	if p.ProfilePhotoURL != nil {
		a.PhotoURL = *p.ProfilePhotoURL
	}
	return a
}

func (m haulingDriverMode) FindByPhone(ctx context.Context, phone string) (driverlink.Account, bool, error) {
	p, ok, err := m.accounts.ByPhone(ctx, phone)
	return haulingAccount(p), ok, err
}

func (m haulingDriverMode) FindByEmail(ctx context.Context, email string) (driverlink.Account, bool, error) {
	p, ok, err := m.accounts.ByEmail(ctx, email)
	return haulingAccount(p), ok, err
}

func (m haulingDriverMode) Enroll(ctx context.Context, phone, email string) (driverlink.Account, error) {
	p, err := m.auth.EnrollDriver(ctx, phone, email)
	return haulingAccount(p), err
}

func (m haulingDriverMode) Access(ctx context.Context, providerID, sessionID string) (driverlink.Access, error) {
	result, err := m.auth.DriverAccess(ctx, providerID, driverlink.ModeSessionID(sessionID, driverlink.Hauling))
	if err != nil {
		return driverlink.Access{}, err
	}
	return driverlink.Access{Token: result.AccessToken, ExpiresAt: result.ExpiresAt, Extras: driverlink.ExtrasFrom(result.TokenResult)}, nil
}

func (m haulingDriverMode) Presence(ctx context.Context, providerID string) (driverlink.Presence, error) {
	state, err := m.availability.GetStatus(ctx, providerID)
	if err != nil {
		return driverlink.Presence{}, err
	}
	active, err := m.accounts.HasActiveJob(ctx, providerID)
	if err != nil {
		return driverlink.Presence{}, err
	}
	return driverlink.Presence{Online: state.Status == "online", ActiveJob: active}, nil
}

func (m haulingDriverMode) EndSession(ctx context.Context, sessionID string) error {
	return m.auth.EndDriverSession(ctx, driverlink.ModeSessionID(sessionID, driverlink.Hauling))
}

func (m haulingDriverMode) ListAccounts(ctx context.Context, afterID string, limit int) ([]driverlink.Account, error) {
	providers, err := m.accounts.List(ctx, afterID, limit)
	if err != nil {
		return nil, err
	}
	out := make([]driverlink.Account, 0, len(providers))
	for _, p := range providers {
		out = append(out, haulingAccount(p))
	}
	return out, nil
}
