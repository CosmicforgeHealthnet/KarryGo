package admincommands

import (
	"context"
	"encoding/json"
	"errors"
	"strconv"

	"cosmicforge/logistics/services/payment-wallet-service/internal/platform/audit"
	"cosmicforge/logistics/services/payment-wallet-service/internal/platform/financeauth"
	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// OperationWalletAdjustment is the finance approval policy operation that
// governs an HQ wallet adjustment (seeded by migration 000025).
const OperationWalletAdjustment = "WALLET_ADJUSTMENT_APPROVAL"

// Legacy ledger identities used by individual wallet adjustments.
const (
	platformOwnerType          = "platform"
	platformOwnerID            = "karry-go"
	accountPlatformAdjustments = "platform_wallet_adjustment"
	adjustmentTransactionType  = "admin_wallet_adjustment"
	adjustmentCurrency         = "NGN"
)

const (
	holderActive     = "ACTIVE"
	holderRestricted = "RESTRICTED"
)

type holder struct {
	id, ownerType, ownerID, status string
	restriction                    *string
	version                        int64
}

func lockHolder(ctx context.Context, tx pgx.Tx, id string) (holder, error) {
	var h holder
	if _, err := uuid.Parse(id); err != nil {
		return h, admincommand.ErrNotFound
	}
	err := tx.QueryRow(ctx, `SELECT id::text,owner_type,owner_id,status,restriction,admin_version FROM wallet_holders WHERE id=$1 FOR UPDATE`, id).Scan(&h.id, &h.ownerType, &h.ownerID, &h.status, &h.restriction, &h.version)
	if errors.Is(err, pgx.ErrNoRows) {
		return h, admincommand.ErrNotFound
	}
	return h, err
}

// approvalUsable re-checks, inside Wallet, that an HQ approval, when one is
// carried, was decided by someone other than the executing staff member. No
// approval is required: the HQ staff member with the permission decides.
func approvalUsable(in admincommand.Execution) bool {
	a := in.Command.Approval
	return a == nil || a.ApproverRef != "" && a.ApproverRef != in.Staff
}

func approverOf(in admincommand.Execution) (string, string) {
	if in.Command.Approval == nil {
		return "", ""
	}
	return in.Command.Approval.ApprovalID, in.Command.Approval.ApproverRef
}

func recordHolderHistory(ctx context.Context, tx pgx.Tx, in admincommand.Execution, h holder, next string, restriction *string) error {
	_, approver := approverOf(in)
	_, err := tx.Exec(ctx, `INSERT INTO wallet_holder_history(holder_id,action,prior_state,resulting_state,restriction,staff_ref,approver_ref,reason_code,operation_id) VALUES($1,$2,$3,$4,$5,$6,NULLIF($7,''),$8,$9)`, h.id, in.Action, h.status, next, restriction, in.Staff, approver, in.ReasonCode, in.OperationID)
	return err
}

// applyHolderRestriction restricts or unrestricts one customer or provider
// wallet. Wallet's spend and withdrawal transactions read the holder row, so
// the restriction takes effect on the next movement.
func (e Executor) applyHolderRestriction(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	if e.Audit == nil {
		return admincommand.Transition{}, admincommand.ErrDisabled
	}
	if !approvalUsable(in) {
		return admincommand.Transition{}, admincommand.ErrRejected
	}
	h, err := lockHolder(ctx, tx, in.SubjectID)
	if err != nil {
		return admincommand.Transition{}, err
	}
	if h.version != in.ExpectedVersion {
		return admincommand.Transition{}, admincommand.ErrConflict
	}
	next, outcome := holderRestricted, "WALLET_RESTRICTED_BY_WALLET"
	var restriction *string
	if in.Action == "RESTRICT_WALLET" {
		value := in.Params["restriction"]
		if h.restriction != nil && *h.restriction == value {
			return admincommand.Transition{}, admincommand.ErrRejected
		}
		restriction = &value
	} else {
		if h.status != holderRestricted {
			return admincommand.Transition{}, admincommand.ErrRejected
		}
		next, outcome = holderActive, "WALLET_UNRESTRICTED_BY_WALLET"
	}
	tag, err := tx.Exec(ctx, `UPDATE wallet_holders SET status=$2,restriction=$3,admin_version=admin_version+1,reason_code=$4,changed_by=$5,updated_at=now() WHERE id=$1 AND admin_version=$6`, h.id, next, restriction, in.ReasonCode, in.Staff, h.version)
	if err != nil {
		return admincommand.Transition{}, err
	}
	if tag.RowsAffected() != 1 {
		return admincommand.Transition{}, admincommand.ErrConflict
	}
	if err = recordHolderHistory(ctx, tx, in, h, next, restriction); err != nil {
		return admincommand.Transition{}, err
	}
	if err = e.Audit.Record(ctx, tx, audit.Entry{ActorType: financeauth.ActorUser, ActorID: in.Staff, Action: "wallet_holder.status_changed", ResourceType: "wallet_holder", ResourceID: h.id, PreviousValues: map[string]any{"status": h.status, "restriction": h.restriction}, NewValues: map[string]any{"status": next, "restriction": restriction}, Reason: in.ReasonCode, RequestID: in.OperationID, CorrelationID: in.OperationID}); err != nil {
		return admincommand.Transition{}, err
	}
	return admincommand.Transition{PriorVersion: h.version, PriorState: h.status, ResultingState: next, Outcome: outcome}, nil
}

func ensureLegacyAccount(ctx context.Context, tx pgx.Tx, ownerType, ownerID, accountType, normal string) (string, string, error) {
	var id, side string
	err := tx.QueryRow(ctx, `INSERT INTO wallet_accounts(id,owner_type,owner_id,account_type,currency,normal_balance) VALUES($1,$2,$3,$4,$5,$6)
 ON CONFLICT (owner_type,owner_id,account_type,currency) DO UPDATE SET updated_at=wallet_accounts.updated_at
 RETURNING id::text,normal_balance`, uuid.NewString(), ownerType, ownerID, accountType, adjustmentCurrency, normal).Scan(&id, &side)
	return id, side, err
}

// holderAccountType is the balance an adjustment moves: the customer's
// spendable wallet or the provider's payable earnings.
func holderAccountType(ownerType string) string {
	if ownerType == "customer" {
		return "customer_available"
	}
	return "provider_payable"
}

// adjustWallet posts one balanced journal between the holder's balance and
// the platform adjustment account. Wallet's finance approval policy governs
// it; a debit never takes the balance below zero unless that policy allows.
func (e Executor) adjustWallet(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	if e.Audit == nil {
		return admincommand.Transition{}, admincommand.ErrDisabled
	}
	amount, err := strconv.ParseInt(in.Params["amount_minor"], 10, 64)
	if err != nil || amount <= 0 {
		return admincommand.Transition{}, admincommand.ErrRejected
	}
	direction := in.Params["direction"]
	if direction != "CREDIT" && direction != "DEBIT" {
		return admincommand.Transition{}, admincommand.ErrRejected
	}
	h, err := lockHolder(ctx, tx, in.SubjectID)
	if err != nil {
		return admincommand.Transition{}, err
	}
	if h.version != in.ExpectedVersion {
		return admincommand.Transition{}, admincommand.ErrConflict
	}
	// A mode wallet combined into a driver's wallet holds no money any more;
	// adjust the driver's wallet instead of leaving a stray balance here.
	if h.ownerType == "provider" {
		var combined bool
		if err = tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM provider_identity_aliases WHERE owner_id=$1)`, h.ownerID).Scan(&combined); err != nil {
			return admincommand.Transition{}, err
		}
		if combined {
			return admincommand.Transition{}, admincommand.ErrRejected
		}
	}
	// The executor requested and decides this adjustment; an active policy
	// must govern the operation (a carried HQ approver must be someone else).
	policy, err := hqApprovalSatisfies(ctx, tx, in, "", OperationWalletAdjustment, "")
	if err != nil {
		return admincommand.Transition{}, admincommand.ErrRejected
	}
	accountType := holderAccountType(h.ownerType)
	holderAccount, normal, err := ensureLegacyAccount(ctx, tx, h.ownerType, h.ownerID, accountType, "credit")
	if err != nil {
		return admincommand.Transition{}, err
	}
	platformAccount, _, err := ensureLegacyAccount(ctx, tx, platformOwnerType, platformOwnerID, accountPlatformAdjustments, "debit")
	if err != nil {
		return admincommand.Transition{}, err
	}
	if _, err = tx.Exec(ctx, `SELECT id FROM wallet_accounts WHERE id=$1 FOR UPDATE`, holderAccount); err != nil {
		return admincommand.Transition{}, err
	}
	var balance int64
	if err = tx.QueryRow(ctx, `SELECT COALESCE(sum(CASE WHEN side=$2 THEN amount_kobo ELSE -amount_kobo END),0) FROM ledger_entries WHERE account_id=$1`, holderAccount, normal).Scan(&balance); err != nil {
		return admincommand.Transition{}, err
	}
	if direction == "DEBIT" && !policy.AllowNegativeBalance && balance < amount {
		return admincommand.Transition{}, admincommand.ErrRejected
	}
	debitAccount, creditAccount := platformAccount, holderAccount
	if direction == "DEBIT" {
		debitAccount, creditAccount = holderAccount, platformAccount
	}
	approvalID, approver := approverOf(in)
	metadata, _ := json.Marshal(map[string]any{"holder_id": h.id, "direction": direction, "reason_code": in.ReasonCode, "staff_ref": in.Staff, "approval_id": approvalID, "approval_policy_id": policy.ID})
	transactionID := uuid.NewString()
	tag, err := tx.Exec(ctx, `INSERT INTO ledger_transactions(id,reference,transaction_type,status,source_service,source_reference,idempotency_key,metadata) VALUES($1,$2,$3,'posted','payment-wallet-service',$4,$5,$6) ON CONFLICT DO NOTHING`, transactionID, "ldt_"+uuid.NewString(), adjustmentTransactionType, in.OperationID, in.IdempotencyKey, metadata)
	if err != nil {
		return admincommand.Transition{}, err
	}
	if tag.RowsAffected() != 1 {
		// The same idempotency key already posted an adjustment journal.
		return admincommand.Transition{}, admincommand.ErrConflict
	}
	memo := "Administrative wallet adjustment"
	for _, line := range []struct{ account, side string }{{debitAccount, "debit"}, {creditAccount, "credit"}} {
		if _, err = tx.Exec(ctx, `INSERT INTO ledger_entries(transaction_id,account_id,side,amount_kobo,currency,memo) VALUES($1,$2,$3,$4,$5,$6)`, transactionID, line.account, line.side, amount, adjustmentCurrency, memo); err != nil {
			return admincommand.Transition{}, err
		}
	}
	note := in.Params["note"]
	if _, err = tx.Exec(ctx, `INSERT INTO wallet_adjustments(holder_id,owner_type,owner_id,account_type,direction,amount_kobo,currency,reason_code,note,ledger_transaction_id,approval_policy_id,idempotency_key,operation_id,staff_ref,approval_id,approver_ref) VALUES($1,$2,$3,$4,$5,$6,$7,$8,NULLIF($9,''),$10,$11,$12,$13,$14,NULLIF($15,'')::uuid,NULLIF($16,''))`, h.id, h.ownerType, h.ownerID, accountType, direction, amount, adjustmentCurrency, in.ReasonCode, note, transactionID, policy.ID, in.IdempotencyKey, in.OperationID, in.Staff, approvalID, approver); err != nil {
		return admincommand.Transition{}, err
	}
	tag, err = tx.Exec(ctx, `UPDATE wallet_holders SET admin_version=admin_version+1,updated_at=now() WHERE id=$1 AND admin_version=$2`, h.id, h.version)
	if err != nil {
		return admincommand.Transition{}, err
	}
	if tag.RowsAffected() != 1 {
		return admincommand.Transition{}, admincommand.ErrConflict
	}
	if err = recordHolderHistory(ctx, tx, in, h, h.status, h.restriction); err != nil {
		return admincommand.Transition{}, err
	}
	if err = e.Audit.Record(ctx, tx, audit.Entry{ActorType: financeauth.ActorUser, ActorID: in.Staff, Action: "wallet_holder.adjusted", ResourceType: "wallet_holder", ResourceID: h.id, NewValues: map[string]any{"direction": direction, "amountMinor": amount, "currency": adjustmentCurrency, "accountType": accountType, "ledgerTransactionId": transactionID, "approvalPolicyId": policy.ID}, Reason: in.ReasonCode, RequestID: in.OperationID, CorrelationID: in.OperationID}); err != nil {
		return admincommand.Transition{}, err
	}
	return admincommand.Transition{PriorVersion: h.version, PriorState: h.status, ResultingState: h.status, Outcome: "WALLET_ADJUSTED_BY_WALLET"}, nil
}

// resetTransactionPin clears a PIN and its lockout. The holder then sets a new
// PIN through Wallet's normal PIN flow; withdrawals need a PIN until then.
func (e Executor) resetTransactionPin(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	if e.Audit == nil {
		return admincommand.Transition{}, admincommand.ErrDisabled
	}
	if !approvalUsable(in) {
		return admincommand.Transition{}, admincommand.ErrRejected
	}
	if _, err := uuid.Parse(in.SubjectID); err != nil {
		return admincommand.Transition{}, admincommand.ErrNotFound
	}
	var prior string
	var version int64
	err := tx.QueryRow(ctx, `SELECT CASE WHEN pin_hash='' THEN 'NOT_SET' WHEN locked_until>now() THEN 'LOCKED' ELSE 'SET' END,admin_version FROM provider_transaction_pins WHERE id=$1 FOR UPDATE`, in.SubjectID).Scan(&prior, &version)
	if errors.Is(err, pgx.ErrNoRows) {
		return admincommand.Transition{}, admincommand.ErrNotFound
	}
	if err != nil {
		return admincommand.Transition{}, err
	}
	if version != in.ExpectedVersion {
		return admincommand.Transition{}, admincommand.ErrConflict
	}
	if prior == "NOT_SET" {
		return admincommand.Transition{}, admincommand.ErrRejected
	}
	if _, err = tx.Exec(ctx, `UPDATE provider_transaction_pins SET pin_hash='',failed_attempts=0,locked_until=NULL,admin_version=admin_version+1,reset_at=now(),reset_by=$2,updated_at=now() WHERE id=$1`, in.SubjectID, in.Staff); err != nil {
		return admincommand.Transition{}, err
	}
	if err = e.Audit.Record(ctx, tx, audit.Entry{ActorType: financeauth.ActorUser, ActorID: in.Staff, Action: "transaction_pin.reset", ResourceType: "transaction_pin", ResourceID: in.SubjectID, PreviousValues: map[string]any{"state": prior}, NewValues: map[string]any{"state": "NOT_SET"}, Reason: in.ReasonCode, RequestID: in.OperationID, CorrelationID: in.OperationID}); err != nil {
		return admincommand.Transition{}, err
	}
	return admincommand.Transition{PriorVersion: version, PriorState: prior, ResultingState: "NOT_SET", Outcome: "TRANSACTION_PIN_RESET_BY_WALLET"}, nil
}
