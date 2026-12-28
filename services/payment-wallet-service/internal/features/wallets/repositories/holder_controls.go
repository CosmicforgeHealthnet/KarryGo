package walletrepositories

import (
	"context"

	"cosmicforge/logistics/shared/go/apperrors"
	"github.com/jackc/pgx/v5"
)

// Restrictions an administrator (via Centralized Admin) can place on an
// individual customer or provider wallet. They are enforced here, in Wallet's
// own spend and withdrawal transactions, never by the caller.
const (
	RestrictionSpendBlocked       = "SPEND_BLOCKED"
	RestrictionWithdrawalsBlocked = "WITHDRAWALS_BLOCKED"
	RestrictionAllBlocked         = "ALL_BLOCKED"
)

// RestrictionBlocks reports whether a restriction stops a spend (withdraw ==
// false) or a withdrawal (withdraw == true).
func RestrictionBlocks(restriction string, withdraw bool) bool {
	switch restriction {
	case RestrictionAllBlocked:
		return true
	case RestrictionSpendBlocked:
		return !withdraw
	case RestrictionWithdrawalsBlocked:
		return withdraw
	}
	return false
}

// requireHolderMay refuses a spend or withdrawal from a restricted wallet.
// The holder row is read FOR SHARE so a concurrent restriction either commits
// first (and blocks this movement) or waits for it to finish.
func requireHolderMay(ctx context.Context, tx pgx.Tx, ownerType, ownerID string, withdraw bool) error {
	// A driver's combined wallet is restricted when any wallet combined into
	// it is: a restriction placed on a mode wallet keeps applying after the
	// merge.
	rows, err := tx.Query(ctx, `
		SELECT restriction FROM wallet_holders
		WHERE owner_type = $1 AND status = 'RESTRICTED'
		  AND (owner_id = $2 OR owner_id IN (
		      SELECT owner_id FROM provider_identity_aliases WHERE 'driver:' || driver_id = $2))
		FOR SHARE`, ownerType, ownerID)
	if err != nil {
		return err
	}
	blocked := false
	for rows.Next() {
		var restriction string
		if err := rows.Scan(&restriction); err != nil {
			rows.Close()
			return err
		}
		if RestrictionBlocks(restriction, withdraw) {
			blocked = true
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	if !blocked {
		return nil
	}
	if withdraw {
		return apperrors.Forbidden("Withdrawals from this wallet are restricted. Please contact support.", nil)
	}
	return apperrors.Forbidden("Payments from this wallet are restricted. Please contact support.", nil)
}
