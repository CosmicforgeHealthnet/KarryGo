package integration_test

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"

	"cosmicforge/logistics/services/payment-wallet-service/internal/database"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/admincommands"
	"cosmicforge/logistics/services/payment-wallet-service/internal/features/adminresources"
	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
	"cosmicforge/logistics/services/payment-wallet-service/internal/platform/audit"
	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminowner"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"cosmicforge/logistics/shared/go/apperrors"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// HQ restricts, adjusts and resets individual customer and provider wallets
// through Wallet's own command executor. Restrictions are enforced by
// Wallet's spend and withdrawal paths; adjustments are balanced journals
// against the platform adjustment account under the finance approval policy.
func TestPostgresWalletHolderRestrictionAdjustmentAndPinReset(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	repo := walletrepositories.NewPostgresWalletRepository(pool)
	executor := admincommands.Executor{Audit: audit.NewRecorder()}
	staff, approver := "hq-staff-"+uuid.NewString(), "hq-approver-"+uuid.NewString()

	apply := func(staffRef, action, kind, id string, version int64, params map[string]string, approverRef string) (admincommand.Transition, error) {
		var out admincommand.Transition
		err := database.WithinTx(ctx, pool, func(tx pgx.Tx) error {
			in := admincommand.Execution{Command: admincommand.Command{ContractVersion: admincommands.Spec().Contract, OperationID: uuid.NewString(), SubjectKind: kind, SubjectID: id, Action: action, ExpectedVersion: version, IdempotencyKey: "idem-" + uuid.NewString(), ReasonCode: "HQ_REVIEW", Params: params, RequestedAt: time.Now().UTC()}, Spec: admincommands.Spec().Actions[action], DecisionID: uuid.NewString(), Staff: staffRef, Purpose: "financial-review", Scope: adminpolicy.Scope{Product: "karryam"}, Now: time.Now().UTC()}
			if approverRef != "" {
				in.Command.Approval = &admincommand.Approval{ApprovalID: uuid.NewString(), ApproverRef: approverRef, IntentDigest: strings.Repeat("a", 64), ApprovedAt: time.Now().UTC()}
			}
			var err error
			out, err = executor.Apply(ctx, tx, in)
			return err
		})
		return out, err
	}
	holderOf := func(ownerType, ownerID, accountType string) string {
		if _, err := pool.Exec(ctx, `INSERT INTO wallet_accounts(id,owner_type,owner_id,account_type,currency,normal_balance) VALUES($1,$2,$3,$4,'NGN','credit') ON CONFLICT DO NOTHING`, uuid.NewString(), ownerType, ownerID, accountType); err != nil {
			t.Fatal(err)
		}
		var id string
		if err := pool.QueryRow(ctx, `SELECT id::text FROM wallet_holders WHERE owner_type=$1 AND owner_id=$2`, ownerType, ownerID).Scan(&id); err != nil {
			t.Fatalf("holder not created with the account: %v", err)
		}
		return id
	}
	balance := func(ownerType, ownerID, accountType string) int64 {
		var value int64
		if err := pool.QueryRow(ctx, `SELECT COALESCE(sum(CASE WHEN e.side=a.normal_balance THEN e.amount_kobo ELSE -e.amount_kobo END),0) FROM wallet_accounts a LEFT JOIN ledger_entries e ON e.account_id=a.id WHERE a.owner_type=$1 AND a.owner_id=$2 AND a.account_type=$3`, ownerType, ownerID, accountType).Scan(&value); err != nil {
			t.Fatal(err)
		}
		return value
	}

	customer := "cust-" + uuid.NewString()
	holder := holderOf("customer", customer, "customer_available")

	// No second approval is required (owner decision 2026-12-05): the HQ
	// staff member adjusts directly, through Wallet's balanced journal under
	// the adjustment policy. A carried approval must come from someone else.
	credit := map[string]string{"direction": "CREDIT", "amount_minor": "10000", "note": "Goodwill for a failed trip"}
	if _, err := apply(staff, "ADJUST_WALLET", "wallet-holders", holder, 1, credit, staff); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("self-approved adjustment: %v", err)
	}
	if _, err := apply(staff, "ADJUST_WALLET", "wallet-holders", holder, 7, credit, ""); !errors.Is(err, admincommand.ErrConflict) {
		t.Fatalf("stale version: %v", err)
	}
	if out, err := apply(staff, "ADJUST_WALLET", "wallet-holders", holder, 1, credit, ""); err != nil || out.Outcome != "WALLET_ADJUSTED_BY_WALLET" {
		t.Fatalf("credit without a second approval: %#v %v", out, err)
	}
	if got := balance("customer", customer, "customer_available"); got != 10000 {
		t.Fatalf("credited balance = %d", got)
	}
	var debits, credits int64
	var policy string
	if err := pool.QueryRow(ctx, `SELECT sum(CASE WHEN e.side='debit' THEN e.amount_kobo ELSE 0 END),sum(CASE WHEN e.side='credit' THEN e.amount_kobo ELSE 0 END),max(w.approval_policy_id) FROM wallet_adjustments w JOIN ledger_entries e ON e.transaction_id=w.ledger_transaction_id WHERE w.holder_id=$1`, holder).Scan(&debits, &credits, &policy); err != nil || debits != credits || debits != 10000 || policy != "fapp_platform_wallet_adjustment_v1" {
		t.Fatalf("adjustment journal is not balanced under the policy: %d/%d %q %v", debits, credits, policy, err)
	}
	// A debit never takes the balance below zero under the platform policy.
	if _, err := apply(staff, "ADJUST_WALLET", "wallet-holders", holder, 2, map[string]string{"direction": "DEBIT", "amount_minor": "20000"}, approver); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("overdraw debit: %v", err)
	}
	if _, err := apply(staff, "ADJUST_WALLET", "wallet-holders", holder, 2, map[string]string{"direction": "DEBIT", "amount_minor": "2000"}, approver); err != nil {
		t.Fatalf("debit: %v", err)
	}
	if got := balance("customer", customer, "customer_available"); got != 8000 {
		t.Fatalf("debited balance = %d", got)
	}

	// SPEND_BLOCKED stops Wallet's own wallet-payment path until lifted.
	if out, err := apply(staff, "RESTRICT_WALLET", "wallet-holders", holder, 3, map[string]string{"restriction": "SPEND_BLOCKED"}, approver); err != nil || out.ResultingState != "RESTRICTED" {
		t.Fatalf("restrict: %#v %v", out, err)
	}
	if _, err := apply(staff, "RESTRICT_WALLET", "wallet-holders", holder, 4, map[string]string{"restriction": "SPEND_BLOCKED"}, approver); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("repeat restriction: %v", err)
	}
	intent, _, err := repo.CreatePaymentIntent(ctx, walletrepositories.CreatePaymentIntentInput{ID: uuid.NewString(), Reference: "pi_" + uuid.NewString(), SourceService: "driver-dispatch-delivery-service", SourceReference: uuid.NewString(), CustomerID: customer, AmountKobo: 3000, Currency: "NGN", PaymentMethod: walletmodels.PaymentMethodWallet, Status: walletmodels.PaymentStatusPending})
	if err != nil {
		t.Fatal(err)
	}
	if _, err = repo.HoldPaymentFromWallet(ctx, intent.ID, "hold-"+uuid.NewString()); apperrors.From(err).Code != apperrors.CodeForbidden {
		t.Fatalf("restricted wallet paid: %v", err)
	}
	if out, err := apply(staff, "UNRESTRICT_WALLET", "wallet-holders", holder, 4, nil, approver); err != nil || out.ResultingState != "ACTIVE" {
		t.Fatalf("unrestrict: %#v %v", out, err)
	}
	if _, err = repo.HoldPaymentFromWallet(ctx, intent.ID, "hold-"+uuid.NewString()); err != nil {
		t.Fatalf("unrestricted wallet refused: %v", err)
	}
	if got := balance("customer", customer, "customer_available"); got != 5000 {
		t.Fatalf("balance after payment = %d", got)
	}

	// WITHDRAWALS_BLOCKED stops a provider withdrawal; spending is untouched.
	provider := uuid.NewString()
	providerHolder := holderOf("provider", "dispatch:"+provider, "provider_payable")
	if _, err := apply(staff, "ADJUST_WALLET", "wallet-holders", providerHolder, 1, map[string]string{"direction": "CREDIT", "amount_minor": "5000"}, approver); err != nil {
		t.Fatal(err)
	}
	bank := uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO provider_bank_accounts(id,provider_type,provider_id,bank_code,account_number,account_name,recipient_code) VALUES($1,'dispatch',$2,'058','0123456789','Test Rider',$3)`, bank, provider, "RCP_"+uuid.NewString()); err != nil {
		t.Fatal(err)
	}
	if _, err := apply(staff, "RESTRICT_WALLET", "wallet-holders", providerHolder, 2, map[string]string{"restriction": "WITHDRAWALS_BLOCKED"}, approver); err != nil {
		t.Fatal(err)
	}
	if _, _, err = repo.RequestWithdrawal(ctx, walletrepositories.CreateWithdrawalInput{ProviderType: "dispatch", ProviderID: provider, BankAccountID: bank, AmountKobo: 1000, Currency: "NGN", IdempotencyKey: uuid.NewString()}); apperrors.From(err).Code != apperrors.CodeForbidden {
		t.Fatalf("restricted provider withdrew: %v", err)
	}
	if _, err := apply(staff, "UNRESTRICT_WALLET", "wallet-holders", providerHolder, 3, nil, approver); err != nil {
		t.Fatal(err)
	}
	if _, _, err = repo.RequestWithdrawal(ctx, walletrepositories.CreateWithdrawalInput{ProviderType: "dispatch", ProviderID: provider, BankAccountID: bank, AmountKobo: 1000, Currency: "NGN", IdempotencyKey: uuid.NewString()}); err != nil {
		t.Fatalf("unrestricted provider withdrawal refused: %v", err)
	}

	// PIN reset clears the hash and the lockout; the provider sets a new PIN.
	pin, err := repo.CreateTransactionPin(ctx, "dispatch", provider, "$2a$10$PRIVATE_HASH_MATERIAL")
	if err != nil {
		t.Fatal(err)
	}
	locked := time.Now().Add(time.Hour)
	if _, err = repo.UpdateTransactionPin(ctx, "dispatch", provider, pin.PinHash, 0, &locked); err != nil {
		t.Fatal(err)
	}
	if _, err := apply(staff, "RESET_TRANSACTION_PIN", "transaction-pins", pin.ID, 1, nil, staff); !errors.Is(err, admincommand.ErrRejected) {
		t.Fatalf("self-approved reset: %v", err)
	}
	if out, err := apply(staff, "RESET_TRANSACTION_PIN", "transaction-pins", pin.ID, 1, nil, ""); err != nil || out.PriorState != "LOCKED" || out.ResultingState != "NOT_SET" {
		t.Fatalf("reset without a second approval: %#v %v", out, err)
	}
	if _, err = repo.GetTransactionPin(ctx, "dispatch", provider); apperrors.From(err).Code != apperrors.CodeNotFound {
		t.Fatalf("reset PIN still readable: %v", err)
	}
	if _, err = repo.CreateTransactionPin(ctx, "dispatch", provider, "$2a$10$NEW"); err != nil {
		t.Fatalf("provider cannot set a new PIN after reset: %v", err)
	}
	if _, err = repo.CreateTransactionPin(ctx, "dispatch", provider, "$2a$10$OVERWRITE"); apperrors.From(err).Code != apperrors.CodeConflict {
		t.Fatalf("set PIN overwritten: %v", err)
	}

	// Every new projection compiles against the migrated schema, stays inside
	// its definition and never discloses the PIN hash.
	profile := adminowner.WalletProfile()
	var entryID string
	if err := pool.QueryRow(ctx, `SELECT e.id::text FROM wallet_adjustments w JOIN ledger_entries e ON e.transaction_id=w.ledger_transaction_id WHERE w.holder_id=$1 LIMIT 1`, holder).Scan(&entryID); err != nil {
		t.Fatal(err)
	}
	var adjustmentID string
	if err := pool.QueryRow(ctx, `SELECT id::text FROM wallet_adjustments WHERE holder_id=$1 LIMIT 1`, holder).Scan(&adjustmentID); err != nil {
		t.Fatal(err)
	}
	tx, err := pool.BeginTx(ctx, pgx.TxOptions{AccessMode: pgx.ReadOnly})
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx)
	for kind, ref := range map[string]string{"wallet-holders": holder, "wallet-entries": entryID, "wallet-adjustments": adjustmentID, "transaction-pins": pin.ID} {
		item, err := adminresources.Source().Read(ctx, tx, kind, ref, true)
		if err != nil {
			t.Fatalf("read %s: %v", kind, err)
		}
		if err := adminowner.ValidateResource(item, profile.Definitions[kind], true); err != nil {
			t.Fatalf("%s outside its definition: %v %#v", kind, err, item)
		}
		raw, _ := json.Marshal(item)
		if strings.Contains(string(raw), "$2a$") || strings.Contains(string(raw), "PRIVATE") {
			t.Fatalf("%s disclosed secret material: %s", kind, raw)
		}
		if _, err := adminresources.Source().Binding(ctx, tx, kind, ref); err != nil {
			t.Fatalf("bind %s: %v", kind, err)
		}
		if _, err := adminresources.Source().Read(ctx, tx, kind, "999999999", false); !errors.Is(err, pgx.ErrNoRows) {
			t.Fatalf("absent %s: %v", kind, err)
		}
	}
	item, _ := adminresources.Source().Read(ctx, tx, "wallet-holders", holder, true)
	if item.SourceVersion == nil || *item.SourceVersion != 5 || len(item.Timeline) != 4 {
		t.Fatalf("holder version/timeline: %#v", item)
	}
	if version, state, err := executor.Current(ctx, tx, "transaction-pins", pin.ID); err != nil || version != 2 || state != "SET" {
		t.Fatalf("pin current: %d %s %v", version, state, err)
	}
}
