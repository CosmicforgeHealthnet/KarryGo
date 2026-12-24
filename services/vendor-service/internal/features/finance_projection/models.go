package finance_projection

import (
	"context"
	"time"
)

const (
	PermissionRead     = "vendor.finance.read"
	PermissionWithdraw = "vendor.finance.withdraw"
	WithdrawalStepUp   = "finance.withdrawal"
)

type Actor struct {
	StaffID   string
	VendorID  string
	SessionID string
}

type Authorizer interface {
	Authorize(context.Context, string, string, *string) (bool, error)
}

type StepUpConsumer interface {
	ConsumeGrant(context.Context, string, string, string, string, string) error
}

type Summary struct {
	OwnerID       string `json:"owner_id"`
	Currency      string `json:"currency"`
	AvailableKobo int64  `json:"available_kobo"`
	PendingKobo   int64  `json:"pending_kobo"`
	// The smallest and largest single withdrawal, so the app can say so
	// before the vendor verifies.
	WithdrawalMinKobo int64 `json:"withdrawal_min_kobo"`
	WithdrawalMaxKobo int64 `json:"withdrawal_max_kobo"`
}

// Earning is one order's money: sales, what came off, and what the vendor
// keeps, released or still on its way.
type Earning struct {
	VendorOrderID   string    `json:"vendor_order_id"`
	Status          string    `json:"status"`
	SalesMinor      int64     `json:"sales_minor"`
	DiscountMinor   int64     `json:"discount_minor"`
	CommissionMinor int64     `json:"commission_minor"`
	DeliveryMinor   int64     `json:"delivery_minor"`
	RefundedMinor   int64     `json:"refunded_minor"`
	EarnedMinor     int64     `json:"earned_minor"`
	ReleasedMinor   int64     `json:"released_minor"`
	OnItsWayMinor   int64     `json:"on_its_way_minor"`
	CreatedAt       time.Time `json:"created_at"`
	UpdatedAt       time.Time `json:"updated_at"`
}

// Bank is one bank a payout account can be at.
type Bank struct {
	Name string `json:"name"`
	Code string `json:"code"`
}

type Transaction struct {
	Reference       string    `json:"reference"`
	TransactionType string    `json:"transaction_type"`
	Side            string    `json:"side"`
	AmountKobo      int64     `json:"amount_kobo"`
	Currency        string    `json:"currency"`
	Memo            string    `json:"memo"`
	CreatedAt       time.Time `json:"created_at"`
}

type BankAccount struct {
	ExternalRef         string `json:"external_ref"`
	BankCode            string `json:"bank_code"`
	MaskedAccount       string `json:"masked_account"`
	ResolvedAccountName string `json:"resolved_account_name"`
	Status              string `json:"status"`
}

type Withdrawal struct {
	ID            string    `json:"id"`
	Reference     string    `json:"reference"`
	BankAccountID string    `json:"bank_account_id"`
	AmountKobo    int64     `json:"amount_kobo"`
	Currency      string    `json:"currency"`
	Status        string    `json:"status"`
	FailureReason string    `json:"failure_reason,omitempty"`
	CreatedAt     time.Time `json:"created_at"`
	UpdatedAt     time.Time `json:"updated_at"`
}

type WithdrawalCommand struct {
	BankAccountID  string
	AmountKobo     int64
	Currency       string
	IdempotencyKey string
	StepUpGrantID  string
}

type Authority interface {
	Summary(context.Context, string) (Summary, error)
	Transactions(context.Context, string, int, time.Time) ([]Transaction, error)
	BankAccounts(context.Context, string) ([]BankAccount, error)
	RequestWithdrawal(context.Context, string, WithdrawalCommand) (Withdrawal, error)
	Withdrawals(context.Context, string) ([]Withdrawal, error)
	Withdrawal(context.Context, string, string) (Withdrawal, error)
	Earnings(context.Context, string, time.Time, time.Time, int) ([]Earning, error)
	Banks(context.Context) ([]Bank, error)
}
