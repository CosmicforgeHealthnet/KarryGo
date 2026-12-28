package walletrepositories

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	"cosmicforge/logistics/shared/go/apperrors"
)

// The combined driver wallet.
//
// A mode account ("taxi:<id>", "dispatch:<id>", "truck_provider:<id>") that
// has been linked to a driver is an alias of the driver's wallet
// ("driver:<id>"). Two rules make that hold everywhere:
//
//   - Writes: ensureAccount resolves a provider owner before it creates or
//     returns an account, so every posting addressed to an alias -- job
//     settlement, managed settlement, commerce release, referral credits,
//     withdrawal reservations -- lands in the driver's account. It takes a
//     transaction-scoped advisory lock on the addressed owner first, which
//     LinkProviderToDriver also takes, so a posting either commits before
//     the link (and its balance is then moved) or resolves to the driver.
//   - Reads: balances and history are read across the driver's whole group
//     (the driver account plus every alias), with the transfers that moved
//     balances between them left out of history.

// DriverLinkInput is one identity.driver.linked.v1 event.
type DriverLinkInput struct {
	DriverID      string
	ProviderType  string
	ProviderID    string
	ServiceLine   string
	SourceEventID string
	LinkedAt      time.Time
}

// DriverLinkResult says what linking did.
type DriverLinkResult struct {
	DriverID string `json:"driver_id"`
	// ProviderType and ProviderID name the mode wallet that was combined, as
	// the wallet keys it (haulage is "truck_provider").
	ProviderType string `json:"provider_type"`
	ProviderID   string `json:"provider_id"`
	// Created is false when the link already existed (a redelivered event).
	Created bool `json:"created"`
	// MovedKobo is the balance moved per account type (signed: a negative
	// referral balance moves as a negative amount).
	MovedKobo           map[string]int64 `json:"moved_kobo"`
	BankAccountsMoved   int              `json:"bank_accounts_moved"`
	BankAccountsRetired int              `json:"bank_accounts_retired"`
	WithdrawalsMoved    int              `json:"withdrawals_moved"`
	PinKept             string           `json:"pin_kept"`
}

// PIN outcomes reported in DriverLinkResult.PinKept.
const (
	PinKeptNone     = "none"
	PinKeptDriver   = "driver"
	PinKeptIncoming = "incoming"
)

const driverWalletMergeMemo = "Combined into driver wallet"

// DriverProviderType is the provider_type a driver's own wallet rows use.
const DriverProviderType = walletmodels.ProviderTypeDriver

func driverOwnerID(driverID string) string { return providerOwnerID(DriverProviderType, driverID) }

func isDriverOwner(ownerID string) bool {
	return strings.HasPrefix(ownerID, DriverProviderType+":")
}

// lockProviderOwner serializes everything that writes to or links one
// provider owner. The driver's own wallet needs no lock: it is never an alias.
func lockProviderOwner(ctx context.Context, tx pgx.Tx, ownerID string) error {
	_, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended('wallet-provider-owner:' || $1, 27))`, ownerID)
	return err
}

// resolveProviderOwner returns the wallet a provider owner's money belongs
// in: the driver's when the owner is a linked mode account, else itself.
func resolveProviderOwner(ctx context.Context, q interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}, ownerID string) (string, error) {
	if ownerID == "" || isDriverOwner(ownerID) {
		return ownerID, nil
	}
	var driverID string
	err := q.QueryRow(ctx, `SELECT driver_id FROM provider_identity_aliases WHERE owner_id = $1`, ownerID).Scan(&driverID)
	if errors.Is(err, pgx.ErrNoRows) {
		return ownerID, nil
	}
	if err != nil {
		return "", err
	}
	return driverOwnerID(driverID), nil
}

// lockAndResolveProviderOwner is the write-side resolution: lock the owner
// that was addressed, then read its link (a link committed while waiting for
// the lock is seen, because the read runs after the lock is held).
func lockAndResolveProviderOwner(ctx context.Context, tx pgx.Tx, ownerType, ownerID string) (string, error) {
	if ownerType != walletmodels.OwnerTypeProvider || ownerID == "" || isDriverOwner(ownerID) {
		return ownerID, nil
	}
	if err := lockProviderOwner(ctx, tx, ownerID); err != nil {
		return "", err
	}
	return resolveProviderOwner(ctx, tx, ownerID)
}

// ownerGroup is every owner id whose accounts make up one wallet: for a
// driver (or any of its aliases) the driver account plus every alias; for
// anything else just the owner itself.
func (r *PostgresWalletRepository) ownerGroup(ctx context.Context, ownerType, ownerID string) ([]string, error) {
	if ownerType != walletmodels.OwnerTypeProvider || ownerID == "" {
		return []string{ownerID}, nil
	}
	resolved, err := resolveProviderOwner(ctx, r.db, ownerID)
	if err != nil {
		return nil, err
	}
	if !isDriverOwner(resolved) {
		return []string{resolved}, nil
	}
	group := []string{resolved}
	rows, err := r.db.Query(ctx, `SELECT owner_id FROM provider_identity_aliases WHERE driver_id = $1 ORDER BY linked_at, owner_id`,
		strings.TrimPrefix(resolved, DriverProviderType+":"))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var alias string
		if err := rows.Scan(&alias); err != nil {
			return nil, err
		}
		group = append(group, alias)
	}
	return group, rows.Err()
}

// CanonicalProvider is the identity a provider's wallet screens act as: the
// driver for a driver token or for a linked mode account, else unchanged.
func (r *PostgresWalletRepository) CanonicalProvider(ctx context.Context, providerType, providerID string) (string, string, error) {
	if providerType == DriverProviderType || providerType == "" || providerID == "" {
		return providerType, providerID, nil
	}
	resolved, err := resolveProviderOwner(ctx, r.db, providerOwnerID(providerType, providerID))
	if err != nil {
		return "", "", err
	}
	if isDriverOwner(resolved) {
		return DriverProviderType, strings.TrimPrefix(resolved, DriverProviderType+":"), nil
	}
	return providerType, providerID, nil
}

// DriverLinkedAccount is one mode account linked to a driver.
type DriverLinkedAccount struct {
	ProviderType string
	ProviderID   string
	ServiceLine  string
	LinkedAt     time.Time
}

// DriverLinkedAccounts lists a driver's linked mode accounts, oldest first.
func (r *PostgresWalletRepository) DriverLinkedAccounts(ctx context.Context, driverID string) ([]DriverLinkedAccount, error) {
	rows, err := r.db.Query(ctx, `
		SELECT provider_type, provider_id, service_line, linked_at
		FROM provider_identity_aliases WHERE driver_id = $1 ORDER BY linked_at, owner_id`, driverID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var accounts []DriverLinkedAccount
	for rows.Next() {
		var account DriverLinkedAccount
		if err := rows.Scan(&account.ProviderType, &account.ProviderID, &account.ServiceLine, &account.LinkedAt); err != nil {
			return nil, err
		}
		accounts = append(accounts, account)
	}
	return accounts, rows.Err()
}

// LinkProviderToDriver records that a mode account belongs to a driver and,
// in the same transaction, combines it into the driver's wallet: balances
// move by balanced transfers, bank accounts and withdrawal history move
// across, and the most recently chosen PIN is kept.
//
// It is safe to repeat: a redelivered event finds the link and every balance
// already at zero, and moves nothing. Linking an account that already belongs
// to a different driver is refused.
func (r *PostgresWalletRepository) LinkProviderToDriver(ctx context.Context, in DriverLinkInput) (DriverLinkResult, error) {
	result := DriverLinkResult{DriverID: in.DriverID, ProviderType: in.ProviderType, ProviderID: in.ProviderID,
		MovedKobo: map[string]int64{}, PinKept: PinKeptNone}
	aliasOwner := providerOwnerID(in.ProviderType, in.ProviderID)
	driverOwner := driverOwnerID(in.DriverID)
	err := r.withTx(ctx, func(tx pgx.Tx) error {
		if err := lockProviderOwner(ctx, tx, aliasOwner); err != nil {
			return err
		}
		// Two links for the same driver arriving together would otherwise race
		// on the driver's bank accounts and PIN.
		if err := lockProviderOwner(ctx, tx, driverOwner); err != nil {
			return err
		}
		var holder string
		err := tx.QueryRow(ctx, `SELECT driver_id FROM provider_identity_aliases WHERE owner_id = $1`, aliasOwner).Scan(&holder)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
			linkedAt := in.LinkedAt
			if linkedAt.IsZero() {
				linkedAt = time.Now().UTC()
			}
			if _, err := tx.Exec(ctx, `
				INSERT INTO provider_identity_aliases (provider_type, provider_id, driver_id, service_line, source_event_id, linked_at)
				VALUES ($1, $2, $3, $4, $5, $6)`,
				in.ProviderType, in.ProviderID, in.DriverID, in.ServiceLine, in.SourceEventID, linkedAt); err != nil {
				return err
			}
			result.Created = true
		case err != nil:
			return err
		case holder != in.DriverID:
			return apperrors.Conflict("This account is already part of another driver's wallet.", nil)
		}
		if err := r.moveBalances(ctx, tx, in, aliasOwner, driverOwner, &result); err != nil {
			return err
		}
		if err := r.moveBankAccounts(ctx, tx, in, &result); err != nil {
			return err
		}
		if err := r.moveWithdrawals(ctx, tx, in, &result); err != nil {
			return err
		}
		return r.mergeTransactionPin(ctx, tx, in, &result)
	})
	if err != nil {
		return DriverLinkResult{}, err
	}
	return result, nil
}

func (r *PostgresWalletRepository) moveBalances(ctx context.Context, tx pgx.Tx, in DriverLinkInput, aliasOwner, driverOwner string, result *DriverLinkResult) error {
	rows, err := tx.Query(ctx, `
		SELECT id::text, account_type, currency, normal_balance
		FROM wallet_accounts
		WHERE owner_type = $1 AND owner_id = $2
		ORDER BY account_type, currency
		FOR UPDATE`, walletmodels.OwnerTypeProvider, aliasOwner)
	if err != nil {
		return err
	}
	type source struct{ id, accountType, currency, normal string }
	var sources []source
	for rows.Next() {
		var s source
		if err := rows.Scan(&s.id, &s.accountType, &s.currency, &s.normal); err != nil {
			rows.Close()
			return err
		}
		sources = append(sources, s)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	for _, s := range sources {
		balance, err := r.accountBalanceTx(ctx, tx, s.id)
		if err != nil {
			return err
		}
		if balance == 0 {
			continue
		}
		target, err := r.ensureAccount(ctx, tx, walletmodels.OwnerTypeProvider, driverOwner, s.accountType, s.currency, s.normal)
		if err != nil {
			return err
		}
		amount := balance
		// Drain the source: its balance side is the normal side, so a positive
		// balance leaves by the opposite side and arrives on the normal side.
		leaveSide, arriveSide := walletmodels.SideDebit, walletmodels.SideCredit
		if s.normal == walletmodels.NormalDebit {
			leaveSide, arriveSide = walletmodels.SideCredit, walletmodels.SideDebit
		}
		if amount < 0 {
			amount = -amount
			leaveSide, arriveSide = arriveSide, leaveSide
		}
		if err := r.postLedgerTransaction(ctx, tx, walletmodels.LedgerTransaction{
			ID:              uuid.NewString(),
			Reference:       "ldt_" + uuid.NewString(),
			TransactionType: walletmodels.TransactionDriverWalletMerge,
			Status:          postedStatus,
			Metadata: map[string]interface{}{
				"from_owner_id":   aliasOwner,
				"to_owner_id":     driverOwner,
				"account_type":    s.accountType,
				"driver_id":       in.DriverID,
				"source_event_id": in.SourceEventID,
			},
		}, []walletmodels.LedgerEntry{
			{AccountID: s.id, Side: leaveSide, AmountKobo: amount, Currency: s.currency, Memo: driverWalletMergeMemo},
			{AccountID: target.ID, Side: arriveSide, AmountKobo: amount, Currency: s.currency, Memo: driverWalletMergeMemo},
		}); err != nil {
			return err
		}
		result.MovedKobo[s.accountType] += balance
	}
	return nil
}

// moveBankAccounts hands the mode account's payout accounts to the driver.
// One the driver already has (same bank and number) is retired rather than
// duplicated; past withdrawals still point at it, so it is never deleted.
// Afterwards the default is whichever default was chosen most recently.
func (r *PostgresWalletRepository) moveBankAccounts(ctx context.Context, tx pgx.Tx, in DriverLinkInput, result *DriverLinkResult) error {
	var previousDefault *string
	var previousDefaultAt time.Time
	pick := func(id string, at time.Time) {
		if previousDefault == nil || at.After(previousDefaultAt) {
			value := id
			previousDefault, previousDefaultAt = &value, at
		}
	}
	defaults, err := tx.Query(ctx, `
		SELECT id::text, updated_at FROM provider_bank_accounts
		WHERE is_default AND status = 'active'
		  AND ((provider_type = $1 AND provider_id = $2) OR (provider_type = $3 AND provider_id = $4))`,
		DriverProviderType, in.DriverID, in.ProviderType, in.ProviderID)
	if err != nil {
		return err
	}
	for defaults.Next() {
		var id string
		var at time.Time
		if err := defaults.Scan(&id, &at); err != nil {
			defaults.Close()
			return err
		}
		pick(id, at)
	}
	defaults.Close()
	if err := defaults.Err(); err != nil {
		return err
	}

	// The driver's own copy of an account comes back if they had removed it,
	// so an account still in use in the mode wallet is not lost.
	if _, err := tx.Exec(ctx, `
		UPDATE provider_bank_accounts mine SET status = 'active', updated_at = now()
		FROM provider_bank_accounts incoming
		WHERE mine.provider_type = $3 AND mine.provider_id = $4 AND mine.status <> 'active'
		  AND incoming.provider_type = $1 AND incoming.provider_id = $2 AND incoming.status = 'active'
		  AND mine.bank_code = incoming.bank_code AND mine.account_number = incoming.account_number`,
		in.ProviderType, in.ProviderID, DriverProviderType, in.DriverID); err != nil {
		return err
	}
	retired, err := tx.Exec(ctx, `
		UPDATE provider_bank_accounts incoming
		SET status = 'removed', is_default = false, updated_at = now()
		WHERE incoming.provider_type = $1 AND incoming.provider_id = $2 AND incoming.status = 'active'
		  AND EXISTS (
		      SELECT 1 FROM provider_bank_accounts mine
		      WHERE mine.provider_type = $3 AND mine.provider_id = $4
		        AND mine.bank_code = incoming.bank_code AND mine.account_number = incoming.account_number)`,
		in.ProviderType, in.ProviderID, DriverProviderType, in.DriverID)
	if err != nil {
		return err
	}
	result.BankAccountsRetired = int(retired.RowsAffected())
	if _, err := tx.Exec(ctx, `UPDATE provider_bank_accounts SET is_default = false
		WHERE is_default AND provider_type = $1 AND provider_id = $2`, DriverProviderType, in.DriverID); err != nil {
		return err
	}
	moved, err := tx.Exec(ctx, `
		UPDATE provider_bank_accounts SET provider_type = $3, provider_id = $4, is_default = false
		WHERE provider_type = $1 AND provider_id = $2 AND status = 'active'`,
		in.ProviderType, in.ProviderID, DriverProviderType, in.DriverID)
	if err != nil {
		return err
	}
	result.BankAccountsMoved = int(moved.RowsAffected())
	// A retired duplicate may have been the default; its twin takes over.
	if previousDefault != nil {
		var twin string
		err := tx.QueryRow(ctx, `
			SELECT mine.id::text FROM provider_bank_accounts chosen
			JOIN provider_bank_accounts mine
			  ON mine.provider_type = $2 AND mine.provider_id = $3 AND mine.status = 'active'
			 AND mine.bank_code = chosen.bank_code AND mine.account_number = chosen.account_number
			WHERE chosen.id = $1`, *previousDefault, DriverProviderType, in.DriverID).Scan(&twin)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
			previousDefault = nil
		case err != nil:
			return err
		default:
			previousDefault = &twin
		}
	}
	if previousDefault == nil {
		var newest string
		err := tx.QueryRow(ctx, `
			SELECT id::text FROM provider_bank_accounts
			WHERE provider_type = $1 AND provider_id = $2 AND status = 'active'
			ORDER BY created_at DESC LIMIT 1`, DriverProviderType, in.DriverID).Scan(&newest)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		previousDefault = &newest
	}
	_, err = tx.Exec(ctx, `UPDATE provider_bank_accounts SET is_default = true WHERE id = $1`, *previousDefault)
	return err
}

// moveWithdrawals moves withdrawal history (and any in flight: its reserved
// amount moved with the balances) to the driver. A withdrawal whose retry key
// the driver already used stays where it is; it still settles correctly,
// because its ledger owner resolves to the driver.
func (r *PostgresWalletRepository) moveWithdrawals(ctx context.Context, tx pgx.Tx, in DriverLinkInput, result *DriverLinkResult) error {
	moved, err := tx.Exec(ctx, `
		UPDATE withdrawals w SET provider_type = $3, provider_id = $4, updated_at = now()
		WHERE w.provider_type = $1 AND w.provider_id = $2
		  AND (w.idempotency_key = '' OR NOT EXISTS (
		      SELECT 1 FROM withdrawals mine
		      WHERE mine.provider_type = $3 AND mine.provider_id = $4 AND mine.idempotency_key = w.idempotency_key))`,
		in.ProviderType, in.ProviderID, DriverProviderType, in.DriverID)
	if err != nil {
		return err
	}
	result.WithdrawalsMoved = int(moved.RowsAffected())
	return nil
}

// mergeTransactionPin keeps one PIN: the one chosen most recently. A PIN
// cleared by an administrator counts as no PIN.
func (r *PostgresWalletRepository) mergeTransactionPin(ctx context.Context, tx pgx.Tx, in DriverLinkInput, result *DriverLinkResult) error {
	type pin struct {
		id    string
		set   bool
		setAt time.Time
	}
	load := func(providerType, providerID string) (*pin, error) {
		var p pin
		var setAt *time.Time
		err := tx.QueryRow(ctx, `
			SELECT id::text, pin_hash <> '', pin_set_at FROM provider_transaction_pins
			WHERE provider_type = $1 AND provider_id = $2 FOR UPDATE`, providerType, providerID).Scan(&p.id, &p.set, &setAt)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, nil
		}
		if err != nil {
			return nil, err
		}
		if setAt != nil {
			p.setAt = *setAt
		}
		return &p, nil
	}
	incoming, err := load(in.ProviderType, in.ProviderID)
	if err != nil {
		return err
	}
	mine, err := load(DriverProviderType, in.DriverID)
	if err != nil {
		return err
	}
	if incoming == nil {
		if mine != nil && mine.set {
			result.PinKept = PinKeptDriver
		}
		return nil
	}
	switch {
	case mine == nil:
		if _, err := tx.Exec(ctx, `UPDATE provider_transaction_pins SET provider_type = $2, provider_id = $3, updated_at = now() WHERE id = $1`,
			incoming.id, DriverProviderType, in.DriverID); err != nil {
			return err
		}
		if incoming.set {
			result.PinKept = PinKeptIncoming
		}
		return nil
	case incoming.set && (!mine.set || incoming.setAt.After(mine.setAt)):
		if _, err := tx.Exec(ctx, `
			UPDATE provider_transaction_pins mine
			SET pin_hash = incoming.pin_hash, failed_attempts = incoming.failed_attempts, locked_until = incoming.locked_until,
			    pin_set_at = incoming.pin_set_at, updated_at = now()
			FROM provider_transaction_pins incoming
			WHERE mine.id = $1 AND incoming.id = $2`, mine.id, incoming.id); err != nil {
			return err
		}
		result.PinKept = PinKeptIncoming
	default:
		if mine.set {
			result.PinKept = PinKeptDriver
		}
	}
	_, err = tx.Exec(ctx, `DELETE FROM provider_transaction_pins WHERE id = $1`, incoming.id)
	return err
}
