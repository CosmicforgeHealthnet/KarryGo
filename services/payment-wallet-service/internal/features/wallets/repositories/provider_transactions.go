package walletrepositories

import (
	"context"
	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
)

// ListProviderTransactions pages a provider's earnings entries. For a driver
// it covers the combined wallet and every mode wallet merged into it.
func (r *PostgresWalletRepository) ListProviderTransactions(ctx context.Context, ownerID, currency string, limit, offset int) ([]walletmodels.WalletTransaction, error) {
	group, err := r.ownerGroup(ctx, walletmodels.OwnerTypeProvider, ownerID)
	if err != nil {
		return nil, err
	}
	rows, err := r.db.Query(ctx, `
		SELECT t.reference,t.transaction_type,e.side,e.amount_kobo,e.currency,e.memo,e.created_at,t.source_service
		FROM ledger_entries e
		JOIN ledger_transactions t ON t.id=e.transaction_id
		JOIN wallet_accounts a ON a.id=e.account_id
		WHERE a.owner_type=$1 AND a.owner_id=ANY($2) AND a.account_type=$3 AND e.currency=$4
		  AND t.transaction_type<>$7
		ORDER BY e.created_at DESC,e.id DESC LIMIT $5 OFFSET $6`,
		walletmodels.OwnerTypeProvider, group, walletmodels.AccountProviderPayable,
		walletmodels.DefaultCurrency(currency), limit, offset, walletmodels.TransactionDriverWalletMerge)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := []walletmodels.WalletTransaction{}
	for rows.Next() {
		var item walletmodels.WalletTransaction
		var sourceService string
		if err := rows.Scan(&item.Reference, &item.TransactionType, &item.Side, &item.AmountKobo, &item.Currency, &item.Memo, &item.CreatedAt, &sourceService); err != nil {
			return nil, err
		}
		item.ServiceLine = walletmodels.ServiceLineForSource(sourceService)
		items = append(items, item)
	}
	return items, rows.Err()
}
