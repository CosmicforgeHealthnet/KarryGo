package walletrepositories

import (
	"context"
	"fmt"
	"time"

	walletmodels "cosmicforge/logistics/services/payment-wallet-service/internal/features/wallets/models"
)

// VendorEarning is one vendor order's money, as the vendor sees it: what the
// customer paid for the goods, what came off, and what the vendor keeps.
type VendorEarning struct {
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

// ListVendorEarnings reads a vendor's orders in a time window, newest first.
// Earned is the merchandise payable plus the vendor's delivery share, less
// refunds; on its way is what is earned but not yet released.
func (r *PostgresWalletRepository) ListVendorEarnings(ctx context.Context, vendorID, currency string, from, to time.Time, limit int) ([]VendorEarning, error) {
	if limit <= 0 || limit > 500 {
		limit = 200
	}
	currency = walletmodels.DefaultCurrency(currency)
	rows, err := r.db.Query(ctx, `
		SELECT vendor_order_id, status,
		       merchandise_gross_minor,
		       vendor_product_discount_minor,
		       platform_commission_minor,
		       COALESCE(effective_vendor_delivery_payable_minor, vendor_delivery_payable_minor),
		       refunded_minor,
		       GREATEST(vendor_merchandise_payable_minor
		                + COALESCE(effective_vendor_delivery_payable_minor, vendor_delivery_payable_minor)
		                - refunded_minor, 0),
		       vendor_released_minor,
		       created_at, updated_at
		FROM commerce_payment_allocations
		WHERE scope = 'VENDOR' AND vendor_id = $1 AND currency = $2
		  AND created_at >= $3 AND created_at < $4
		ORDER BY created_at DESC
		LIMIT $5`, vendorID, currency, from, to, limit)
	if err != nil {
		return nil, fmt.Errorf("vendor earnings: %w", err)
	}
	defer rows.Close()
	values := []VendorEarning{}
	for rows.Next() {
		var v VendorEarning
		if err := rows.Scan(&v.VendorOrderID, &v.Status, &v.SalesMinor, &v.DiscountMinor,
			&v.CommissionMinor, &v.DeliveryMinor, &v.RefundedMinor, &v.EarnedMinor,
			&v.ReleasedMinor, &v.CreatedAt, &v.UpdatedAt); err != nil {
			return nil, fmt.Errorf("vendor earnings: %w", err)
		}
		v.OnItsWayMinor = v.EarnedMinor - v.ReleasedMinor
		if v.OnItsWayMinor < 0 {
			v.OnItsWayMinor = 0
		}
		values = append(values, v)
	}
	return values, rows.Err()
}
