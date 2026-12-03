package integration_test

import (
	"context"
	"testing"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/payment-wallet-service/internal/database"
	"cosmicforge/logistics/services/payment-wallet-service/internal/events"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/models"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/repositories"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/usecases"
)

// TestW8WalletEntryReadAndPostedEvents covers gaps 60-2 and 60-5: posting on
// an organization wallet appends wallet.entry.posted (one per organization
// line, none for platform lines) in the posting's transaction, and the
// organization-scoped ledger-entry read pages those entries without leaking
// another organization's.
func TestW8WalletEntryReadAndPostedEvents(t *testing.T) {
	f := newFinanceFixture(t)
	ctx := context.Background()
	f.ledger.WithPostObserver(usecases.WalletEntryEvents(events.NewOutboxRepository(f.pool)))
	defer f.ledger.WithPostObserver(nil)

	org, other := "org-w8-entries", "org-w8-other"
	post := func(organizationID, key string, amount int64) *models.Journal {
		t.Helper()
		var journal *models.Journal
		err := database.WithinTx(ctx, f.pool, func(tx pgx.Tx) error {
			wallet, err := f.ledger.EnsureAccount(ctx, tx, organizationID, models.OwnerOrganizationWallet, organizationID, models.AccountWalletAvailable, "NGN", models.SideCredit)
			if err != nil {
				return err
			}
			platform, err := f.ledger.EnsureAccount(ctx, tx, "", models.OwnerPlatform, "w8", models.AccountPlatformReceivable, "NGN", models.SideDebit)
			if err != nil {
				return err
			}
			journal, err = f.ledger.Post(ctx, tx, repositories.Posting{OrganizationID: organizationID, JournalType: models.JournalWalletTopUp,
				Currency: "NGN", IdempotencyKey: key, CorrelationID: key, Lines: []repositories.PostingLine{
					{LedgerAccountID: platform.ID, Side: models.SideDebit, AmountMinor: amount},
					{LedgerAccountID: wallet.ID, Side: models.SideCredit, AmountMinor: amount}}})
			return err
		})
		if err != nil {
			t.Fatal(err)
		}
		return journal
	}
	first := post(org, "w8-entry-1", 1500)
	post(org, "w8-entry-2", 700)
	post(other, "w8-entry-other", 900)

	var events int
	if err := f.pool.QueryRow(ctx, `SELECT count(*) FROM finance_outbox WHERE event_type=$1 AND organization_id=$2`,
		usecases.EventWalletEntryPosted, org).Scan(&events); err != nil || events != 2 {
		t.Fatalf("wallet.entry.posted for org=%d err=%v (want 2: platform lines are not announced)", events, err)
	}
	var amount int64
	if err := f.pool.QueryRow(ctx, `SELECT (payload->'payload'->>'amountMinor')::bigint FROM finance_outbox
		WHERE event_type=$1 AND payload->'payload'->>'journalId'=$2`, usecases.EventWalletEntryPosted, first.ID).Scan(&amount); err != nil || amount != 1500 {
		t.Fatalf("event amount=%d err=%v", amount, err)
	}

	meta := serviceMeta("fleet-partner-service", "w8-read", org)
	page, err := f.service.ListLedgerEntries(ctx, meta, repositories.LedgerEntryFilter{OrganizationID: org, Limit: 1})
	if err != nil || len(page) != 1 || page[0].AmountMinor != 1500 || page[0].OwnerType != models.OwnerOrganizationWallet {
		t.Fatalf("first page=%+v err=%v", page, err)
	}
	rest, err := f.service.ListLedgerEntries(ctx, meta, repositories.LedgerEntryFilter{OrganizationID: org,
		AfterPostedAt: page[0].PostedAt, AfterEntryID: page[0].EntryID, Limit: 10})
	if err != nil || len(rest) != 1 || rest[0].AmountMinor != 700 {
		t.Fatalf("second page=%+v err=%v", rest, err)
	}
	if _, err := f.service.ListLedgerEntries(ctx, meta, repositories.LedgerEntryFilter{OrganizationID: org, OwnerType: "PLATFORM"}); err == nil {
		t.Fatal("platform accounts must not be readable")
	}
}
