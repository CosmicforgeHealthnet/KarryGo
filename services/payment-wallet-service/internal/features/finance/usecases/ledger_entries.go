package usecases

import (
	"context"
	"strings"

	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/models"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/repositories"
	"cosmicforge/logistics/services/payment-wallet-service/internal/platform/financeauth"
)

// MaxLedgerEntryPage bounds one ledger-entry page.
const MaxLedgerEntryPage = 500

// ListLedgerEntries reads an organization's wallet and provider sub-wallet
// entries for projection reconciliation (W8, gap 60-5). It is scoped to the
// organization and to the two organization-owned account types; platform
// accounts are never listed.
func (s *Service) ListLedgerEntries(ctx context.Context, meta Meta, filter repositories.LedgerEntryFilter) ([]models.LedgerEntry, error) {
	if err := s.AuthorizeRead(ctx, meta, financeauth.PermTransactionView); err != nil {
		return nil, err
	}
	if strings.TrimSpace(filter.OrganizationID) == "" {
		return nil, financeauth.ErrForbidden
	}
	filter.OwnerType = strings.ToUpper(strings.TrimSpace(filter.OwnerType))
	if filter.OwnerType != "" && filter.OwnerType != "ORGANIZATION_WALLET" && filter.OwnerType != "PROVIDER_EARNING" {
		return nil, ErrInvalid
	}
	if filter.Limit <= 0 || filter.Limit > MaxLedgerEntryPage {
		filter.Limit = 100
	}
	return s.ledger.LedgerEntries(ctx, nil, filter)
}
