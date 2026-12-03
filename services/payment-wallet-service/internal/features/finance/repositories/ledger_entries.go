package repositories

import (
	"context"
	"fmt"
	"time"

	"cosmicforge/logistics/services/payment-wallet-service/internal/database"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/finance/models"
)

// LedgerEntryFilter narrows an organization's ledger-entry read. The
// organization is mandatory and applied to the ledger account, so one
// organization can never page through another's entries.
type LedgerEntryFilter struct {
	OrganizationID string
	OwnerType      string
	OwnerReference string
	Currency       string
	AfterPostedAt  time.Time
	AfterEntryID   string
	Limit          int
}

// LedgerEntries lists posted journal lines on the organization's own ledger
// accounts (its wallet and its provider sub-wallets), oldest first, with a
// (posted_at, entry id) cursor. This is the WALLET_ENTRY read Fleet uses to
// reconcile its finance projection (W8, gap 60-5).
func (r *LedgerRepository) LedgerEntries(ctx context.Context, q database.Querier, f LedgerEntryFilter) ([]models.LedgerEntry, error) {
	if q == nil {
		q = r.db
	}
	rows, err := q.Query(ctx, `
		SELECT l.id, j.id, j.journal_type, j.reference, a.id, a.owner_type, a.owner_ref,
		       l.side, l.amount_minor, l.currency, j.posted_at
		FROM finance_journal_lines l
		JOIN finance_journals j ON j.id = l.journal_id
		JOIN finance_ledger_accounts a ON a.id = l.ledger_account_id
		WHERE a.organization_id = $1
		  AND a.owner_type IN ('ORGANIZATION_WALLET', 'PROVIDER_EARNING')
		  AND ($2 = '' OR a.owner_type = $2)
		  AND ($3 = '' OR a.owner_ref = $3)
		  AND ($4 = '' OR l.currency = $4)
		  AND (j.posted_at, l.id) > ($5::timestamptz, $6)
		ORDER BY j.posted_at, l.id
		LIMIT $7`,
		f.OrganizationID, f.OwnerType, f.OwnerReference, f.Currency, f.AfterPostedAt, f.AfterEntryID, f.Limit)
	if err != nil {
		return nil, fmt.Errorf("finance: list ledger entries: %w", err)
	}
	defer rows.Close()
	entries := []models.LedgerEntry{}
	for rows.Next() {
		var e models.LedgerEntry
		if err := rows.Scan(&e.EntryID, &e.JournalID, &e.JournalType, &e.Reference, &e.LedgerAccountID,
			&e.OwnerType, &e.OwnerReference, &e.Side, &e.AmountMinor, &e.Currency, &e.PostedAt); err != nil {
			return nil, fmt.Errorf("finance: scan ledger entry: %w", err)
		}
		entries = append(entries, e)
	}
	return entries, rows.Err()
}
