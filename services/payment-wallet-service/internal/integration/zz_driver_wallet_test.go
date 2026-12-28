package integration_test

// The combined driver wallet (Phase 4 of the driver merge). Named zz_ so it
// runs after TestMigrationsReplayAndRollback, whose rollback of the newest
// migration is refused while driver links exist.

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
	walletusecases "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/usecases"
	"cosmicforge/logistics/shared/go/apperrors"
	"cosmicforge/logistics/shared/go/referralcontract"
)

// driverWallet is one driver with a taxi and a dispatch account, each with
// its own wallet before linking.
type driverWallet struct {
	pool        *pgxpool.Pool
	repo        *walletrepositories.PostgresWalletRepository
	svc         *walletusecases.WalletService
	eligibility *fakeEligibility
	driverID    string
	taxiID      string
	dispatchID  string
}

func newDriverWallet(t *testing.T) driverWallet {
	t.Helper()
	pool := testPool(t)
	repo := walletrepositories.NewPostgresWalletRepository(pool)
	d := driverWallet{
		pool: pool, repo: repo,
		eligibility: &fakeEligibility{answer: referralcontract.WithdrawalEligibility{Eligible: true}},
		driverID:    uuid.NewString(), taxiID: uuid.NewString(), dispatchID: uuid.NewString(),
	}
	d.svc = walletusecases.NewWalletService(walletusecases.Options{
		Repository: repo, Paystack: &transferPaystack{}, DefaultCurrency: "NGN", WithdrawalMinKobo: 10_000,
		ReferralEligibility: d.eligibility, ReferralPepper: referralPepper, ReferralWithdrawalMinKobo: 500_000,
	})
	return d
}

// startJob creates and holds a paid job for one mode account.
func (d driverWallet) startJob(t *testing.T, sourceService, providerType, providerID string, amount, fee int64) walletmodels.PaymentIntent {
	t.Helper()
	ctx := context.Background()
	customerID := "cust_" + uuid.NewString()
	fundCustomer(t, d.repo, customerID, amount)
	intent, _, err := d.repo.CreatePaymentIntent(ctx, walletrepositories.CreatePaymentIntentInput{
		SourceService: sourceService, SourceReference: "job_" + uuid.NewString(),
		CustomerID: customerID, ProviderID: providerID, ProviderType: providerType,
		AmountKobo: amount, PlatformFeeKobo: fee, Currency: "NGN", PaymentMethod: walletmodels.PaymentMethodWallet,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d.repo.HoldPaymentFromWallet(ctx, intent.ID, "hold_"+intent.ID); err != nil {
		t.Fatal(err)
	}
	return intent
}

func (d driverWallet) earn(t *testing.T, sourceService, providerType, providerID string, amount, fee int64) {
	t.Helper()
	intent := d.startJob(t, sourceService, providerType, providerID, amount, fee)
	if _, err := d.repo.CompleteJob(context.Background(), intent.SourceService, intent.SourceReference, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
}

func (d driverWallet) link(t *testing.T, line, providerID string) walletrepositories.DriverLinkResult {
	t.Helper()
	result, err := d.svc.LinkDriverAccount(context.Background(), walletusecases.LinkDriverInput{
		DriverID: d.driverID, ServiceLine: line, ProviderType: line, ProviderID: providerID,
		LinkedAt: time.Now().UTC(), SourceEventID: "evt_" + uuid.NewString(),
	})
	if err != nil {
		t.Fatalf("link %s: %v", line, err)
	}
	return result
}

// rawBalance is one account's own balance, ignoring driver groups.
func rawBalance(t *testing.T, pool *pgxpool.Pool, ownerID, accountType string) int64 {
	t.Helper()
	var balance int64
	err := pool.QueryRow(context.Background(), `
		SELECT COALESCE(SUM(CASE WHEN e.side = a.normal_balance THEN e.amount_kobo ELSE -e.amount_kobo END), 0)
		FROM wallet_accounts a LEFT JOIN ledger_entries e ON e.account_id = a.id
		WHERE a.owner_type = 'provider' AND a.owner_id = $1 AND a.account_type = $2`, ownerID, accountType).Scan(&balance)
	if err != nil {
		t.Fatal(err)
	}
	return balance
}

// ledgerTotal sums every balance of one account type across the whole
// ledger: moving money between wallets must never change it.
func ledgerTotal(t *testing.T, pool *pgxpool.Pool, accountType string) int64 {
	t.Helper()
	var total int64
	err := pool.QueryRow(context.Background(), `
		SELECT COALESCE(SUM(CASE WHEN e.side = a.normal_balance THEN e.amount_kobo ELSE -e.amount_kobo END), 0)
		FROM wallet_accounts a JOIN ledger_entries e ON e.account_id = a.id
		WHERE a.account_type = $1`, accountType).Scan(&total)
	if err != nil {
		t.Fatal(err)
	}
	return total
}

func (d driverWallet) creditReferral(t *testing.T, providerType, providerID string, amount int64) {
	t.Helper()
	if _, err := d.svc.PostReferralCredit(context.Background(), walletusecases.ReferralPostingRequest{
		OwnerType: "provider", OwnerID: providerID, ProviderType: providerType, Balance: "earnings", AmountKobo: amount,
		IdempotencyKey: key("dw-ref"), Reference: "dw_" + uuid.NewString(), Reason: "provider_commission",
	}); err != nil {
		t.Fatal(err)
	}
}

// Linking moves every mode balance into the driver's wallet with balanced
// transfers: the mode wallets end at zero and no ledger total changes.
func TestDriverWallet_LinkMovesBalancesWithoutChangingTotals(t *testing.T) {
	d := newDriverWallet(t)
	d.earn(t, "taxi-service", "taxi", d.taxiID, 1_000_000, 150_000)
	d.earn(t, "dispatch-delivery-service", "dispatch", d.dispatchID, 400_000, 60_000)
	d.creditReferral(t, "taxi", d.taxiID, 250_000)

	payableBefore := ledgerTotal(t, d.pool, walletmodels.AccountProviderPayable)
	referralBefore := ledgerTotal(t, d.pool, walletmodels.AccountProviderReferralAvailable)

	first := d.link(t, "taxi", d.taxiID)
	if !first.Created || first.MovedKobo[walletmodels.AccountProviderPayable] != 850_000 ||
		first.MovedKobo[walletmodels.AccountProviderReferralAvailable] != 250_000 {
		t.Fatalf("taxi link = %+v", first)
	}
	d.link(t, "dispatch", d.dispatchID)

	if got := ledgerTotal(t, d.pool, walletmodels.AccountProviderPayable); got != payableBefore {
		t.Fatalf("provider payable total changed: %d -> %d", payableBefore, got)
	}
	if got := ledgerTotal(t, d.pool, walletmodels.AccountProviderReferralAvailable); got != referralBefore {
		t.Fatalf("referral total changed: %d -> %d", referralBefore, got)
	}
	for _, owner := range []string{"taxi:" + d.taxiID, "dispatch:" + d.dispatchID} {
		if got := rawBalance(t, d.pool, owner, walletmodels.AccountProviderPayable); got != 0 {
			t.Fatalf("%s still holds %d", owner, got)
		}
	}
	driverOwner := "driver:" + d.driverID
	if got := rawBalance(t, d.pool, driverOwner, walletmodels.AccountProviderPayable); got != 1_190_000 {
		t.Fatalf("driver payable = %d, want 1190000", got)
	}
	s := summary(t, d.repo, walletmodels.OwnerTypeProvider, driverOwner)
	if s.AvailableKobo != 1_190_000 || s.ReferralKobo != 250_000 {
		t.Fatalf("driver summary = %+v", s)
	}
	// The old token's view is the same combined wallet.
	if old := summary(t, d.repo, walletmodels.OwnerTypeProvider, "taxi:"+d.taxiID); old.AvailableKobo != s.AvailableKobo {
		t.Fatalf("taxi view = %+v, driver view = %+v", old, s)
	}
}

// A redelivered link event moves nothing a second time.
func TestDriverWallet_RelinkChangesNothing(t *testing.T) {
	d := newDriverWallet(t)
	d.earn(t, "taxi-service", "taxi", d.taxiID, 500_000, 50_000)
	d.link(t, "taxi", d.taxiID)

	var postings int
	count := func() int {
		if err := d.pool.QueryRow(context.Background(), `
			SELECT count(*) FROM ledger_transactions
			WHERE transaction_type = $1 AND metadata->>'driver_id' = $2`,
			walletmodels.TransactionDriverWalletMerge, d.driverID).Scan(&postings); err != nil {
			t.Fatal(err)
		}
		return postings
	}
	before := count()
	again := d.link(t, "taxi", d.taxiID)
	if again.Created || len(again.MovedKobo) != 0 {
		t.Fatalf("relink = %+v", again)
	}
	if after := count(); after != before {
		t.Fatalf("merge postings %d -> %d", before, after)
	}
	if got := summary(t, d.repo, walletmodels.OwnerTypeProvider, "driver:"+d.driverID).AvailableKobo; got != 450_000 {
		t.Fatalf("driver balance = %d", got)
	}
}

// A job created against the mode account before the link settles into the
// driver's wallet after it: callers keep their payloads.
func TestDriverWallet_SettlementToOldKeyLandsInDriverWallet(t *testing.T) {
	d := newDriverWallet(t)
	intent := d.startJob(t, "driver-hauling-service", "truck_provider", d.taxiID, 300_000, 30_000)
	if _, err := d.svc.LinkDriverAccount(context.Background(), walletusecases.LinkDriverInput{
		DriverID: d.driverID, ServiceLine: "hauling", ProviderType: "hauling", ProviderID: d.taxiID,
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := d.repo.CompleteJob(context.Background(), intent.SourceService, intent.SourceReference, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	if got := rawBalance(t, d.pool, "truck_provider:"+d.taxiID, walletmodels.AccountProviderPayable); got != 0 {
		t.Fatalf("haulage wallet received %d after the link", got)
	}
	if got := rawBalance(t, d.pool, "driver:"+d.driverID, walletmodels.AccountProviderPayable); got != 270_000 {
		t.Fatalf("driver payable = %d, want 270000", got)
	}
	// The history shows the haulage job, tagged with its mode.
	items, err := d.repo.ListProviderTransactions(context.Background(), "driver:"+d.driverID, "NGN", 20, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 || items[0].ServiceLine != "hauling" {
		t.Fatalf("history = %+v", items)
	}
}

// History covers what each mode wallet earned before the link, without the
// internal transfers that combined them.
func TestDriverWallet_HistorySpansModesWithoutMergeTransfers(t *testing.T) {
	d := newDriverWallet(t)
	d.earn(t, "taxi-service", "taxi", d.taxiID, 200_000, 20_000)
	d.earn(t, "dispatch-delivery-service", "dispatch", d.dispatchID, 100_000, 10_000)
	d.link(t, "taxi", d.taxiID)
	d.link(t, "dispatch", d.dispatchID)
	items, err := d.repo.ListProviderTransactions(context.Background(), "driver:"+d.driverID, "NGN", 20, 0)
	if err != nil {
		t.Fatal(err)
	}
	lines := map[string]int64{}
	for _, item := range items {
		if item.TransactionType == walletmodels.TransactionDriverWalletMerge {
			t.Fatalf("merge transfer shown in history: %+v", item)
		}
		lines[item.ServiceLine] += item.AmountKobo
	}
	if len(items) != 2 || lines["taxi"] != 180_000 || lines["dispatch"] != 90_000 {
		t.Fatalf("history = %+v", items)
	}
}

// Bank accounts combine, the most recently chosen default stays default, the
// most recently set PIN is kept, and a withdrawal larger than any one mode
// earned succeeds from the combined balance.
func TestDriverWallet_WithdrawFromCombinedBalance(t *testing.T) {
	d := newDriverWallet(t)
	ctx := context.Background()
	d.earn(t, "taxi-service", "taxi", d.taxiID, 600_000, 60_000)
	d.earn(t, "dispatch-delivery-service", "dispatch", d.dispatchID, 600_000, 60_000)

	if err := d.svc.SetTransactionPin(ctx, "taxi", d.taxiID, "1111"); err != nil {
		t.Fatal(err)
	}
	time.Sleep(10 * time.Millisecond)
	if err := d.svc.SetTransactionPin(ctx, "dispatch", d.dispatchID, "2222"); err != nil {
		t.Fatal(err)
	}
	shared := walletmodels.ProviderBankAccount{BankCode: "058", AccountNumber: "0123456789", AccountName: "Ada Driver"}
	taxiShared := shared
	taxiShared.ProviderType, taxiShared.ProviderID, taxiShared.RecipientCode = "taxi", d.taxiID, "RCP_"+uuid.NewString()
	if _, err := d.repo.CreateProviderBankAccount(ctx, taxiShared); err != nil {
		t.Fatal(err)
	}
	dispatchShared := shared
	dispatchShared.ProviderType, dispatchShared.ProviderID, dispatchShared.RecipientCode = "dispatch", d.dispatchID, "RCP_"+uuid.NewString()
	if _, err := d.repo.CreateProviderBankAccount(ctx, dispatchShared); err != nil {
		t.Fatal(err)
	}
	newest, err := d.repo.CreateProviderBankAccount(ctx, walletmodels.ProviderBankAccount{
		ProviderType: "dispatch", ProviderID: d.dispatchID, BankCode: "044", AccountNumber: "9876543210",
		AccountName: "Ada Driver", RecipientCode: "RCP_" + uuid.NewString(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d.repo.SetDefaultProviderBankAccount(ctx, "dispatch", d.dispatchID, newest.ID); err != nil {
		t.Fatal(err)
	}

	d.link(t, "taxi", d.taxiID)
	second := d.link(t, "dispatch", d.dispatchID)
	if second.PinKept != walletrepositories.PinKeptIncoming || second.BankAccountsRetired != 1 {
		t.Fatalf("dispatch link = %+v", second)
	}

	accounts, err := d.repo.ListProviderBankAccounts(ctx, "driver", d.driverID)
	if err != nil {
		t.Fatal(err)
	}
	if len(accounts) != 2 {
		t.Fatalf("driver bank accounts = %+v", accounts)
	}
	for _, account := range accounts {
		if account.IsDefault != (account.ID == newest.ID) {
			t.Fatalf("default should be the most recent choice %s: %+v", newest.ID, accounts)
		}
	}

	// The older taxi PIN no longer opens the wallet; the newer one does.
	if err := d.svc.VerifyTransactionPin(ctx, "driver", d.driverID, "1111"); err == nil {
		t.Fatal("old PIN still works")
	}
	withdrawal, err := d.svc.RequestWithdrawal(ctx, walletusecases.RequestWithdrawalInput{
		ProviderType: "driver", ProviderID: d.driverID, BankAccountID: newest.ID,
		AmountKobo: 900_000, IdempotencyKey: key("dw-wd"), Pin: "2222",
	})
	if err != nil {
		t.Fatalf("withdraw 9000 from combined 10800: %v", err)
	}
	if withdrawal.ProviderType != "driver" {
		t.Fatalf("withdrawal = %+v", withdrawal)
	}
	if got := summary(t, d.repo, walletmodels.OwnerTypeProvider, "driver:"+d.driverID); got.AvailableKobo != 180_000 || got.PendingKobo != 900_000 {
		t.Fatalf("after withdrawal: %+v", got)
	}
}

// The same mode account cannot join a second driver's wallet.
func TestDriverWallet_AccountBelongsToOneDriver(t *testing.T) {
	d := newDriverWallet(t)
	d.link(t, "taxi", d.taxiID)
	_, err := d.svc.LinkDriverAccount(context.Background(), walletusecases.LinkDriverInput{
		DriverID: uuid.NewString(), ProviderType: "taxi", ProviderID: d.taxiID,
	})
	if appErr := apperrors.From(err); appErr == nil || appErr.Code != apperrors.CodeConflict {
		t.Fatalf("second driver: %v", err)
	}
	// And links are permanent.
	if _, err := d.pool.Exec(context.Background(), `DELETE FROM provider_identity_aliases WHERE provider_id = $1`, d.taxiID); err == nil {
		t.Fatal("deleting a link succeeded")
	}
}

// Referral credits addressed to a mode account after the link land in the
// driver's wallet, while per-account totals stay exact for reconciliation.
func TestDriverWallet_ReferralTotalsStayPerAccount(t *testing.T) {
	d := newDriverWallet(t)
	d.creditReferral(t, "taxi", d.taxiID, 100_000)
	d.link(t, "taxi", d.taxiID)
	d.link(t, "dispatch", d.dispatchID)
	d.creditReferral(t, "taxi", d.taxiID, 40_000)
	d.creditReferral(t, "dispatch", d.dispatchID, 7_000)

	ctx := context.Background()
	taxi, err := d.svc.ReferralTotals(ctx, "provider", d.taxiID, "taxi")
	if err != nil {
		t.Fatal(err)
	}
	dispatch, err := d.svc.ReferralTotals(ctx, "provider", d.dispatchID, "dispatch")
	if err != nil {
		t.Fatal(err)
	}
	if taxi.CreditedKobo != 140_000 || dispatch.CreditedKobo != 7_000 {
		t.Fatalf("totals: taxi=%+v dispatch=%+v", taxi, dispatch)
	}
	if got := rawBalance(t, d.pool, "driver:"+d.driverID, walletmodels.AccountProviderReferralAvailable); got != 147_000 {
		t.Fatalf("driver referral balance = %d", got)
	}
}

// A referral cash-out by the driver is checked against their first linked
// mode account, which referral-service knows.
func TestDriverWallet_ReferralCashOutAsDriver(t *testing.T) {
	d := newDriverWallet(t)
	ctx := context.Background()
	d.creditReferral(t, "taxi", d.taxiID, 800_000)
	d.link(t, "taxi", d.taxiID)
	if err := d.svc.SetTransactionPin(ctx, "driver", d.driverID, "4321"); err != nil {
		t.Fatal(err)
	}
	account, err := d.repo.CreateProviderBankAccount(ctx, walletmodels.ProviderBankAccount{
		ProviderType: "driver", ProviderID: d.driverID, BankCode: "058", AccountNumber: "1112223334",
		AccountName: "Ada Driver", RecipientCode: "RCP_" + uuid.NewString(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d.svc.RequestReferralWithdrawal(ctx, walletusecases.RequestWithdrawalInput{
		ProviderType: "driver", ProviderID: d.driverID, BankAccountID: account.ID,
		AmountKobo: 600_000, IdempotencyKey: key("dw-rw"), Pin: "4321",
	}); err != nil {
		t.Fatalf("referral cash-out: %v", err)
	}
	if n := len(d.eligibility.requests); n != 1 ||
		d.eligibility.requests[0].ActorType != referralcontract.ActorTaxi || d.eligibility.requests[0].ActorID != d.taxiID {
		t.Fatalf("eligibility requests = %+v", d.eligibility.requests)
	}
}

// A restriction placed on a mode wallet keeps blocking withdrawals once it
// is part of the driver's wallet.
func TestDriverWallet_ModeRestrictionStillApplies(t *testing.T) {
	d := newDriverWallet(t)
	ctx := context.Background()
	d.earn(t, "taxi-service", "taxi", d.taxiID, 500_000, 50_000)
	if _, err := d.pool.Exec(ctx, `UPDATE wallet_holders SET status = 'RESTRICTED', restriction = 'WITHDRAWALS_BLOCKED'
		WHERE owner_type = 'provider' AND owner_id = $1`, "taxi:"+d.taxiID); err != nil {
		t.Fatal(err)
	}
	d.link(t, "taxi", d.taxiID)
	if err := d.svc.SetTransactionPin(ctx, "driver", d.driverID, "4321"); err != nil {
		t.Fatal(err)
	}
	account, err := d.repo.CreateProviderBankAccount(ctx, walletmodels.ProviderBankAccount{
		ProviderType: "driver", ProviderID: d.driverID, BankCode: "058", AccountNumber: "5556667778",
		AccountName: "Ada Driver", RecipientCode: "RCP_" + uuid.NewString(),
	})
	if err != nil {
		t.Fatal(err)
	}
	_, err = d.svc.RequestWithdrawal(ctx, walletusecases.RequestWithdrawalInput{
		ProviderType: "driver", ProviderID: d.driverID, BankAccountID: account.ID,
		AmountKobo: 100_000, IdempotencyKey: key("dw-blocked"), Pin: "4321",
	})
	if appErr := apperrors.From(err); appErr == nil || appErr.Code != apperrors.CodeForbidden {
		t.Fatalf("withdrawal from restricted wallet: %v", err)
	}
}

// A mode token acts as its driver once linked.
func TestDriverWallet_CanonicalProvider(t *testing.T) {
	d := newDriverWallet(t)
	ctx := context.Background()
	if typ, id, _ := d.svc.CanonicalProvider(ctx, "taxi", d.taxiID); typ != "taxi" || id != d.taxiID {
		t.Fatalf("unlinked = %s:%s", typ, id)
	}
	d.link(t, "taxi", d.taxiID)
	if typ, id, _ := d.svc.CanonicalProvider(ctx, "taxi", d.taxiID); typ != "driver" || id != d.driverID {
		t.Fatalf("linked = %s:%s", typ, id)
	}
}

// A settlement racing the link either lands before it (and is moved) or
// after it (straight into the driver's wallet): never stranded.
func TestDriverWallet_SettlementRacingTheLinkIsNeverStranded(t *testing.T) {
	for round := 0; round < 5; round++ {
		d := newDriverWallet(t)
		intents := make([]walletmodels.PaymentIntent, 4)
		for i := range intents {
			intents[i] = d.startJob(t, "taxi-service", "taxi", d.taxiID, 100_000, 10_000)
		}
		var wg sync.WaitGroup
		errs := make(chan error, len(intents)+1)
		start := make(chan struct{})
		for _, intent := range intents {
			wg.Add(1)
			go func(intent walletmodels.PaymentIntent) {
				defer wg.Done()
				<-start
				_, err := d.repo.CompleteJob(context.Background(), intent.SourceService, intent.SourceReference, time.Now().UTC())
				errs <- err
			}(intent)
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			_, err := d.svc.LinkDriverAccount(context.Background(), walletusecases.LinkDriverInput{
				DriverID: d.driverID, ProviderType: "taxi", ProviderID: d.taxiID,
			})
			errs <- err
		}()
		close(start)
		wg.Wait()
		close(errs)
		for err := range errs {
			if err != nil {
				t.Fatalf("round %d: %v", round, err)
			}
		}
		if got := rawBalance(t, d.pool, "taxi:"+d.taxiID, walletmodels.AccountProviderPayable); got != 0 {
			t.Fatalf("round %d: %d stranded in the taxi wallet", round, got)
		}
		if got := rawBalance(t, d.pool, "driver:"+d.driverID, walletmodels.AccountProviderPayable); got != 360_000 {
			t.Fatalf("round %d: driver payable = %d, want 360000", round, got)
		}
	}
}
