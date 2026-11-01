package walletusecases

import (
	"context"

	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
	walletrepositories "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/repositories"
)

// WithdrawalStore is the persistence surface for reserving and tracking
// payouts. PostgresWalletRepository implements it; tests substitute a fake.
type WithdrawalStore interface {
	RequestWithdrawal(ctx context.Context, input walletrepositories.CreateWithdrawalInput) (walletmodels.Withdrawal, bool, error)
	CancelWithdrawalReservation(ctx context.Context, withdrawalID string, reason string) (walletmodels.Withdrawal, error)
	MarkWithdrawalTransferStarted(ctx context.Context, withdrawalID string, transferCode string, transferID string, requiresOTP bool) (walletmodels.Withdrawal, error)
	ListWithdrawals(ctx context.Context, providerType string, providerID string, limit int) ([]walletmodels.Withdrawal, error)
}

// CustomerWithdrawalInput is a customer payout request. The customer id always
// comes from the bearer token, never from the body.
type CustomerWithdrawalInput struct {
	CustomerID     string
	BankAccountID  string
	AmountKobo     int64
	Currency       string
	IdempotencyKey string
	Pin            string
}

// RequestCustomerWithdrawal pays a customer out of their available wallet
// balance only. Referral and promotional balances are spend-only and never
// fund it. Limits, PIN lockout, idempotency and the Paystack transfer path are
// the provider ones; a failed or cancelled transfer restores customer_available.
func (s *WalletService) RequestCustomerWithdrawal(ctx context.Context, input CustomerWithdrawalInput) (walletmodels.Withdrawal, error) {
	return s.requestWithdrawal(ctx, RequestWithdrawalInput{
		ProviderType:   walletmodels.WithdrawalOwnerCustomer,
		ProviderID:     input.CustomerID,
		BankAccountID:  input.BankAccountID,
		AmountKobo:     input.AmountKobo,
		Currency:       input.Currency,
		IdempotencyKey: input.IdempotencyKey,
		Pin:            input.Pin,
	}, walletmodels.WithdrawalFromCustomerWallet, "Karry Go wallet withdrawal ")
}

// ListWithdrawals returns an owner's withdrawals, newest first.
func (s *WalletService) ListWithdrawals(ctx context.Context, ownerType string, ownerID string, limit int) ([]walletmodels.Withdrawal, error) {
	return s.withdrawals.ListWithdrawals(ctx, ownerType, ownerID, limit)
}
