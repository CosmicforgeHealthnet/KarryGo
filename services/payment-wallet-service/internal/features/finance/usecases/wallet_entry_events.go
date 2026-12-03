package usecases

import (
	"context"
	"fmt"

	"cosmicforge/logistics/services/payment-wallet-service/internal/database"
	"cosmicforge/logistics/services/payment-wallet-service/internal/events"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/models"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/repositories"
)

// EventWalletEntryPosted announces one posted line on an organization wallet
// or provider sub-wallet account (W8, gap 60-2). Platform-account lines are
// never announced: they are not the organization's money.
const EventWalletEntryPosted = "wallet.entry.posted.v1"

// WalletEntryEvents returns a ledger post observer that appends one
// wallet.entry.posted event per organization-owned journal line to the
// finance outbox, in the posting's own transaction, for the relay to Fleet.
func WalletEntryEvents(outbox *events.OutboxRepository) repositories.PostObserver {
	return func(ctx context.Context, q database.Querier, journal *models.Journal) error {
		for _, line := range journal.Lines {
			var organizationID, ownerType, ownerRef string
			err := q.QueryRow(ctx, `SELECT COALESCE(organization_id, ''), owner_type, owner_ref
				FROM finance_ledger_accounts WHERE id = $1`, line.LedgerAccountID).Scan(&organizationID, &ownerType, &ownerRef)
			if err != nil {
				return fmt.Errorf("wallet entry event: read account: %w", err)
			}
			if organizationID == "" || (ownerType != "ORGANIZATION_WALLET" && ownerType != "PROVIDER_EARNING") {
				continue
			}
			envelope, err := events.NewEnvelope(EventWalletEntryPosted, 1, "WALLET_ENTRY", line.ID, 1,
				organizationID, journal.CorrelationID, journal.ID, models.LedgerEntry{
					EntryID: line.ID, JournalID: journal.ID, JournalType: journal.JournalType,
					Reference: journal.Reference, LedgerAccountID: line.LedgerAccountID, OwnerType: ownerType,
					OwnerReference: ownerRef, Side: line.Side, AmountMinor: line.AmountMinor,
					Currency: line.Currency, PostedAt: journal.PostedAt,
				}, false)
			if err != nil {
				return err
			}
			if err := outbox.Append(ctx, q, envelope); err != nil {
				return err
			}
		}
		return nil
	}
}
