package walletusecases

import (
	"context"
	"errors"
	"fmt"
	"testing"

	walletclients "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/clients"
	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
	"cosmicforge/logistics/shared/go/apperrors"
)

// fakeWithdrawalStore mirrors the repository's reservation rules: the funding
// source picks the balance, a shortfall is a conflict, the idempotency key
// replays, and a cancelled reservation restores the balance it came from.
type fakeWithdrawalStore struct {
	balances    map[string]int64 // owner type:owner id:funding source -> kobo
	byIdemKey   map[string]string
	withdrawals []walletmodels.Withdrawal
}

func newFakeWithdrawalStore() *fakeWithdrawalStore {
	return &fakeWithdrawalStore{balances: map[string]int64{}, byIdemKey: map[string]string{}}
}

func balanceKey(ownerType, ownerID, source string) string {
	return ownerType + ":" + ownerID + ":" + source
}

func (f *fakeWithdrawalStore) find(id string) int {
	for i, w := range f.withdrawals {
		if w.ID == id {
			return i
		}
	}
	return -1
}

func (f *fakeWithdrawalStore) RequestWithdrawal(_ context.Context, input walletrepositories.CreateWithdrawalInput) (walletmodels.Withdrawal, bool, error) {
	idemKey := input.ProviderType + ":" + input.ProviderID + ":" + input.IdempotencyKey
	if id, ok := f.byIdemKey[idemKey]; ok {
		return f.withdrawals[f.find(id)], false, nil
	}
	key := balanceKey(input.ProviderType, input.ProviderID, input.FundingSource)
	if f.balances[key] < input.AmountKobo {
		return walletmodels.Withdrawal{}, false, apperrors.Conflict("Wallet balance is not enough for this withdrawal.", nil)
	}
	f.balances[key] -= input.AmountKobo
	withdrawal := walletmodels.Withdrawal{
		ID:            fmt.Sprintf("wd-%d", len(f.withdrawals)+1),
		Reference:     input.Reference,
		ProviderType:  input.ProviderType,
		ProviderID:    input.ProviderID,
		BankAccountID: input.BankAccountID,
		AmountKobo:    input.AmountKobo,
		Currency:      input.Currency,
		Status:        walletmodels.WithdrawalStatusPending,
		FundingSource: input.FundingSource,
	}
	f.withdrawals = append(f.withdrawals, withdrawal)
	f.byIdemKey[idemKey] = withdrawal.ID
	return withdrawal, true, nil
}

func (f *fakeWithdrawalStore) CancelWithdrawalReservation(_ context.Context, id string, reason string) (walletmodels.Withdrawal, error) {
	i := f.find(id)
	if i < 0 {
		return walletmodels.Withdrawal{}, apperrors.NotFound("Withdrawal could not be found.", nil)
	}
	w := f.withdrawals[i]
	f.balances[balanceKey(w.ProviderType, w.ProviderID, w.FundingSource)] += w.AmountKobo
	f.withdrawals[i].Status = walletmodels.WithdrawalStatusFailed
	f.withdrawals[i].FailureReason = reason
	return f.withdrawals[i], nil
}

func (f *fakeWithdrawalStore) MarkWithdrawalTransferStarted(_ context.Context, id, transferCode, _ string, _ bool) (walletmodels.Withdrawal, error) {
	i := f.find(id)
	if i < 0 {
		return walletmodels.Withdrawal{}, apperrors.NotFound("Withdrawal could not be found.", nil)
	}
	f.withdrawals[i].Status = walletmodels.WithdrawalStatusProcessing
	f.withdrawals[i].PaystackTransferCode = transferCode
	return f.withdrawals[i], nil
}

func (f *fakeWithdrawalStore) ListWithdrawals(_ context.Context, ownerType, ownerID string, _ int) ([]walletmodels.Withdrawal, error) {
	out := []walletmodels.Withdrawal{}
	for _, w := range f.withdrawals {
		if w.ProviderType == ownerType && w.ProviderID == ownerID {
			out = append(out, w)
		}
	}
	return out, nil
}

// transferPaystack adds a funded Paystack balance and a controllable transfer
// outcome to the register-path fake.
type transferPaystack struct {
	fakePaystack
	transferErr error
	transfers   []walletclients.InitiateTransferRequest
}

func (f *transferPaystack) CheckBalance(context.Context) (walletclients.BalanceResponse, error) {
	return walletclients.BalanceResponse{Items: []walletclients.BalanceItem{{Currency: "NGN", Balance: 1_000_000_000}}}, nil
}

func (f *transferPaystack) InitiateTransfer(_ context.Context, req walletclients.InitiateTransferRequest) (walletclients.InitiateTransferResponse, error) {
	f.transfers = append(f.transfers, req)
	if f.transferErr != nil {
		return walletclients.InitiateTransferResponse{}, f.transferErr
	}
	return walletclients.InitiateTransferResponse{ID: 1, TransferCode: "TRF_1", Status: "pending"}, nil
}

const customerOwnerType = walletmodels.WithdrawalOwnerCustomer

type customerFixture struct {
	service     *WalletService
	withdrawals *fakeWithdrawalStore
	paystack    *transferPaystack
}

func newCustomerFixture() customerFixture {
	paystack := &transferPaystack{}
	withdrawals := newFakeWithdrawalStore()
	service := NewWalletService(Options{
		BankStore:         newFakeBankStore(),
		PinStore:          newFakePinStore(),
		Withdrawals:       withdrawals,
		Paystack:          paystack,
		WithdrawalMinKobo: 100_00,
	})
	return customerFixture{service: service, withdrawals: withdrawals, paystack: paystack}
}

func (f customerFixture) registerAccount(t *testing.T, customerID, number string) walletmodels.ProviderBankAccount {
	t.Helper()
	account, err := f.service.RegisterBankAccount(context.Background(), RegisterBankAccountInput{
		ProviderType: customerOwnerType, ProviderID: customerID, BankCode: "035", BankName: "Wema Bank", AccountNumber: number,
	})
	if err != nil {
		t.Fatalf("register customer account: %v", err)
	}
	return account
}

func (f customerFixture) fund(customerID, source string, kobo int64) {
	f.withdrawals.balances[balanceKey(customerOwnerType, customerID, source)] += kobo
}

func (f customerFixture) available(customerID string) int64 {
	return f.withdrawals.balances[balanceKey(customerOwnerType, customerID, walletmodels.WithdrawalFromCustomerWallet)]
}

func customerWithdrawal(customerID, accountID string, amount int64, key string) CustomerWithdrawalInput {
	return CustomerWithdrawalInput{CustomerID: customerID, BankAccountID: accountID, AmountKobo: amount, Currency: "NGN", IdempotencyKey: key, Pin: "1234"}
}

func TestCustomerFirstBankAccountBecomesDefault(t *testing.T) {
	f := newCustomerFixture()
	first := f.registerAccount(t, "cust-1", "0450908723")
	second := f.registerAccount(t, "cust-1", "0450908724")
	if !first.IsDefault || second.IsDefault {
		t.Fatalf("expected only the first customer account to be default: %+v %+v", first, second)
	}
	if first.ProviderType != customerOwnerType {
		t.Fatalf("expected customer owner type, got %q", first.ProviderType)
	}
}

func TestCustomerWithdrawalRequiresPin(t *testing.T) {
	f := newCustomerFixture()
	account := f.registerAccount(t, "cust-1", "0450908723")
	f.fund("cust-1", walletmodels.WithdrawalFromCustomerWallet, 50_000_00)

	input := customerWithdrawal("cust-1", account.ID, 10_000_00, "idem-1")
	input.Pin = ""
	_, err := f.service.RequestCustomerWithdrawal(context.Background(), input)
	assertCode(t, err, apperrors.CodeValidationFailed)

	_, err = f.service.RequestCustomerWithdrawal(context.Background(), customerWithdrawal("cust-1", account.ID, 10_000_00, "idem-1"))
	assertCode(t, err, apperrors.Code("pin_not_set"))
	if len(f.withdrawals.withdrawals) != 0 {
		t.Fatalf("no withdrawal may be reserved without a valid PIN")
	}
}

func TestCustomerWithdrawalPaysFromAvailableBalance(t *testing.T) {
	f := newCustomerFixture()
	ctx := context.Background()
	account := f.registerAccount(t, "cust-1", "0450908723")
	if err := f.service.SetTransactionPin(ctx, customerOwnerType, "cust-1", "1234"); err != nil {
		t.Fatalf("set pin: %v", err)
	}
	f.fund("cust-1", walletmodels.WithdrawalFromCustomerWallet, 50_000_00)

	withdrawal, err := f.service.RequestCustomerWithdrawal(ctx, customerWithdrawal("cust-1", account.ID, 20_000_00, "idem-1"))
	if err != nil {
		t.Fatalf("withdraw: %v", err)
	}
	if withdrawal.FundingSource != walletmodels.WithdrawalFromCustomerWallet || withdrawal.Status != walletmodels.WithdrawalStatusProcessing {
		t.Fatalf("unexpected withdrawal %+v", withdrawal)
	}
	if got := f.available("cust-1"); got != 30_000_00 {
		t.Fatalf("expected 30,000 left, got %d", got)
	}

	replay, err := f.service.RequestCustomerWithdrawal(ctx, customerWithdrawal("cust-1", account.ID, 20_000_00, "idem-1"))
	if err != nil || replay.ID != withdrawal.ID || len(f.paystack.transfers) != 1 {
		t.Fatalf("expected idempotent replay, got %+v err=%v transfers=%d", replay, err, len(f.paystack.transfers))
	}

	list, err := f.service.ListWithdrawals(ctx, customerOwnerType, "cust-1", 0)
	if err != nil || len(list) != 1 {
		t.Fatalf("expected one listed withdrawal, got %+v err=%v", list, err)
	}
}

func TestCustomerWithdrawalInsufficientBalanceRefused(t *testing.T) {
	f := newCustomerFixture()
	ctx := context.Background()
	account := f.registerAccount(t, "cust-1", "0450908723")
	_ = f.service.SetTransactionPin(ctx, customerOwnerType, "cust-1", "1234")
	f.fund("cust-1", walletmodels.WithdrawalFromCustomerWallet, 5_000_00)
	// Spend-only balances never fund a customer withdrawal.
	f.fund("cust-1", walletmodels.WithdrawalFromReferralEarnings, 100_000_00)

	_, err := f.service.RequestCustomerWithdrawal(ctx, customerWithdrawal("cust-1", account.ID, 10_000_00, "idem-1"))
	assertCode(t, err, apperrors.CodeConflict)
	if len(f.paystack.transfers) != 0 {
		t.Fatalf("no transfer may start on a refused withdrawal")
	}
}

func TestCustomerWithdrawalBelowMinimumRefused(t *testing.T) {
	f := newCustomerFixture()
	_, err := f.service.RequestCustomerWithdrawal(context.Background(), customerWithdrawal("cust-1", "acct-1", 50_00, "idem-1"))
	assertCode(t, err, apperrors.CodeValidationFailed)
}

func TestCustomerWithdrawalTransferFailureRestoresBalance(t *testing.T) {
	f := newCustomerFixture()
	ctx := context.Background()
	account := f.registerAccount(t, "cust-1", "0450908723")
	_ = f.service.SetTransactionPin(ctx, customerOwnerType, "cust-1", "1234")
	f.fund("cust-1", walletmodels.WithdrawalFromCustomerWallet, 50_000_00)
	f.paystack.transferErr = errors.New("paystack down")

	withdrawal, err := f.service.RequestCustomerWithdrawal(ctx, customerWithdrawal("cust-1", account.ID, 20_000_00, "idem-1"))
	assertCode(t, err, apperrors.CodeUnavailable)
	if withdrawal.Status != walletmodels.WithdrawalStatusFailed {
		t.Fatalf("expected failed withdrawal, got %+v", withdrawal)
	}
	if got := f.available("cust-1"); got != 50_000_00 {
		t.Fatalf("expected balance restored to 50,000, got %d", got)
	}
}

func TestCustomerPayoutIsolation(t *testing.T) {
	f := newCustomerFixture()
	ctx := context.Background()
	// A provider whose id happens to equal the customer's id.
	providerAccount, err := f.service.RegisterBankAccount(ctx, RegisterBankAccountInput{
		ProviderType: "dispatch", ProviderID: "cust-1", BankCode: "035", AccountNumber: "1111111111",
	})
	if err != nil {
		t.Fatalf("register provider account: %v", err)
	}
	otherCustomer := f.registerAccount(t, "cust-2", "2222222222")
	_ = f.service.SetTransactionPin(ctx, customerOwnerType, "cust-1", "1234")
	f.fund("cust-1", walletmodels.WithdrawalFromCustomerWallet, 50_000_00)

	accounts, _ := f.service.ListBankAccounts(ctx, customerOwnerType, "cust-1")
	if len(accounts) != 0 {
		t.Fatalf("customer must not see provider or other customer accounts, got %+v", accounts)
	}
	for _, foreign := range []string{providerAccount.ID, otherCustomer.ID} {
		_, err = f.service.RequestCustomerWithdrawal(ctx, customerWithdrawal("cust-1", foreign, 10_000_00, "idem-"+foreign))
		assertCode(t, err, apperrors.CodeNotFound)
		assertCode(t, f.service.DeleteBankAccount(ctx, customerOwnerType, "cust-1", foreign), apperrors.CodeNotFound)
		_, err = f.service.SetDefaultBankAccount(ctx, customerOwnerType, "cust-1", foreign)
		assertCode(t, err, apperrors.CodeNotFound)
	}
	if f.available("cust-1") != 50_000_00 {
		t.Fatalf("refused withdrawals must not move money")
	}

	if set, _ := f.service.TransactionPinStatus(ctx, "dispatch", "cust-1"); set {
		t.Fatalf("customer PIN must not apply to a provider with the same id")
	}

	// The provider path can never act as a customer owner.
	_, err = f.service.RequestWithdrawal(ctx, RequestWithdrawalInput{
		ProviderType: customerOwnerType, ProviderID: "cust-1", BankAccountID: "x", AmountKobo: 10_000_00, IdempotencyKey: "k", Pin: "1234",
	})
	assertCode(t, err, apperrors.CodeForbidden)
}
