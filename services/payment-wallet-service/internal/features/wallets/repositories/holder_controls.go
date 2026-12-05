package walletrepositories

import (
	"context"
	"errors"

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
	var restriction string
	err := tx.QueryRow(ctx, `SELECT restriction FROM wallet_holders WHERE owner_type=$1 AND owner_id=$2 AND status='RESTRICTED' FOR SHARE`, ownerType, ownerID).Scan(&restriction)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	if !RestrictionBlocks(restriction, withdraw) {
		return nil
	}
	if withdraw {
		return apperrors.Forbidden("Withdrawals from this wallet are restricted. Please contact support.", nil)
	}
	return apperrors.Forbidden("Payments from this wallet are restricted. Please contact support.", nil)
}
