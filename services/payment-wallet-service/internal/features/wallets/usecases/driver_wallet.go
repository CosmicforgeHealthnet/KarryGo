package walletusecases

import (
	"context"
	"strings"
	"time"

	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
)

// EventDriverLinked is driver-service's announcement that a mode account
// belongs to a driver. It may arrive more than once.
const EventDriverLinked = "identity.driver.linked.v1"

// DriverEventProducer is the only service allowed to announce driver links.
const DriverEventProducer = "driver-service"

// LinkDriverInput is one identity.driver.linked.v1 payload.
type LinkDriverInput struct {
	DriverID      string    `json:"driver_id"`
	ServiceLine   string    `json:"service_line"`
	ProviderType  string    `json:"provider_type"`
	ProviderID    string    `json:"provider_id"`
	LinkedBy      string    `json:"linked_by"`
	LinkedAt      time.Time `json:"linked_at"`
	SourceEventID string    `json:"-"`
}

// walletProviderTypeForLine is the provider_type each mode settles earnings
// under. driver-service names modes by service line; haulage settles as
// "truck_provider", so an event saying "hauling" (as early driver-service
// builds did) still links the right wallet.
var walletProviderTypeForLine = map[string]string{
	"taxi":           "taxi",
	"dispatch":       "dispatch",
	"hauling":        "truck_provider",
	"truck_provider": "truck_provider",
}

// LinkDriverAccount combines a mode account's wallet into its driver's
// wallet. Repeating it changes nothing.
func (s *WalletService) LinkDriverAccount(ctx context.Context, input LinkDriverInput) (walletrepositories.DriverLinkResult, error) {
	driverID := strings.TrimSpace(input.DriverID)
	providerID := strings.TrimSpace(input.ProviderID)
	providerType, known := walletProviderTypeForLine[strings.TrimSpace(input.ProviderType)]
	if !known {
		providerType, known = walletProviderTypeForLine[strings.TrimSpace(input.ServiceLine)]
	}
	var fields []apperrors.FieldViolation
	if driverID == "" || strings.Contains(driverID, ":") {
		fields = append(fields, apperrors.FieldViolation{Field: "driver_id", Message: "Driver id is required."})
	}
	if providerID == "" || strings.Contains(providerID, ":") {
		fields = append(fields, apperrors.FieldViolation{Field: "provider_id", Message: "Provider id is required."})
	}
	if !known {
		fields = append(fields, apperrors.FieldViolation{Field: "provider_type", Message: "Provider type must be taxi, dispatch or hauling."})
	}
	if len(fields) > 0 {
		return walletrepositories.DriverLinkResult{}, apperrors.Validation("Check the driver link.", fields)
	}
	serviceLine := strings.TrimSpace(input.ServiceLine)
	if serviceLine == "" {
		serviceLine = input.ProviderType
	}
	return s.repository.LinkProviderToDriver(ctx, walletrepositories.DriverLinkInput{
		DriverID:      driverID,
		ProviderType:  providerType,
		ProviderID:    providerID,
		ServiceLine:   serviceLine,
		SourceEventID: input.SourceEventID,
		LinkedAt:      input.LinkedAt,
	})
}

// CanonicalProvider is who a provider's wallet screens act as: the driver,
// once the mode account is part of a driver's wallet.
func (s *WalletService) CanonicalProvider(ctx context.Context, providerType, providerID string) (string, string, error) {
	return s.repository.CanonicalProvider(ctx, providerType, providerID)
}

// referralActorFor is the referral-service account a referral cash-out is
// checked against. referral-service knows a person through their mode
// accounts (one person across all of them), so a driver is checked through
// the first mode account linked to them.
func (s *WalletService) referralActorFor(ctx context.Context, providerType, providerID string) (string, string, error) {
	if providerType != walletmodels.ProviderTypeDriver {
		return providerType, providerID, nil
	}
	accounts, err := s.repository.DriverLinkedAccounts(ctx, providerID)
	if err != nil {
		return "", "", err
	}
	if len(accounts) == 0 {
		return "", "", nil
	}
	return accounts[0].ProviderType, accounts[0].ProviderID, nil
}
