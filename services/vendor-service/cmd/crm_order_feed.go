package main

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	crm "cosmicforge/logistics/services/vendor-service/internal/features/crm"
	"cosmicforge/logistics/shared/go/logging"
)

// crmOrderSource is the producer identity the CRM accepts order facts from.
// Commerce orders live in this service, so this service is that producer.
const crmOrderSource = "vendor-order-service"

// crmOrderFeed tells the vendor CRM about every paid commerce order, so the
// vendor's customer list, insights, loyalty and campaigns have real data.
//
// It polls by updated_at rather than hooking each transition: orders move
// through vendor actions, rider events, refunds and platform cancellations,
// and one sweep sees all of them. Each fact carries the order version as its
// event id, so a repeat sweep is a no-op.
type crmOrderFeed struct {
	db       *pgxpool.Pool
	crm      *crm.Service
	interval time.Duration
	mark     time.Time
}

func newCRMOrderFeed(db *pgxpool.Pool, service *crm.Service) *crmOrderFeed {
	return &crmOrderFeed{db: db, crm: service, interval: time.Minute}
}

// Run sweeps until the context ends. The first sweep starts from the last
// order already recorded, which on a fresh database is every order.
func (f *crmOrderFeed) Run(ctx context.Context) error {
	if err := f.db.QueryRow(ctx, `SELECT COALESCE(max(last_observed_at),'epoch'::timestamptz) - interval '1 hour'
		FROM crm_customer_order_facts WHERE source_service=$1`, crmOrderSource).Scan(&f.mark); err != nil {
		logging.Error("crm-order-feed", "start: %v", err)
	}
	ticker := time.NewTicker(f.interval)
	defer ticker.Stop()
	for {
		if err := f.sweep(ctx); err != nil && ctx.Err() == nil {
			logging.Error("crm-order-feed", "sweep: %v", err)
		}
		select {
		case <-ctx.Done():
			return nil
		case <-ticker.C:
		}
	}
}

type crmOrderRow struct {
	id, business, branch, customer, status, currency, domain string
	payable, refunded, version                               int64
	updated                                                  time.Time
	terminal                                                 *time.Time
	receiver                                                 []byte
}

func (f *crmOrderFeed) sweep(ctx context.Context) error {
	for {
		rows, err := f.db.Query(ctx, `
			SELECT v.id,v.business_id,v.branch_id,v.customer_id,v.status,v.currency,v.domain,
			       v.customer_payable_minor,v.refund_refunded_minor,v.version,v.updated_at,v.terminal_at,
			       COALESCE(p.operational_receiver_snapshot,p.receiver_snapshot,'{}'::jsonb)
			  FROM commerce_vendor_orders v
			  JOIN commerce_parent_orders p ON p.id=v.parent_order_id
			 WHERE v.updated_at>$1 AND v.status NOT IN ('CREATED','PENDING_PAYMENT')
			 ORDER BY v.updated_at,v.id LIMIT 200`, f.mark)
		if err != nil {
			return err
		}
		var batch []crmOrderRow
		for rows.Next() {
			var r crmOrderRow
			if err = rows.Scan(&r.id, &r.business, &r.branch, &r.customer, &r.status, &r.currency, &r.domain,
				&r.payable, &r.refunded, &r.version, &r.updated, &r.terminal, &r.receiver); err != nil {
				rows.Close()
				return err
			}
			batch = append(batch, r)
		}
		rows.Close()
		if err = rows.Err(); err != nil {
			return err
		}
		for _, r := range batch {
			if err = f.publish(ctx, r); err != nil {
				// One bad order must not hold back the rest; it is retried
				// when it next changes.
				logging.Error("crm-order-feed", "order %s: %v", r.id, err)
			}
			f.mark = r.updated
		}
		if len(batch) < 200 {
			return nil
		}
	}
}

func (f *crmOrderFeed) publish(ctx context.Context, r crmOrderRow) error {
	state, completedAt := crmOrderState(r)
	net := r.payable - r.refunded
	if net < 0 {
		net = 0
	}
	err := f.crm.ProcessEvent(ctx, crmOrderSource, crm.EventEnvelope{
		EventID:       fmt.Sprintf("%s:v%d", r.id, r.version),
		EventType:     crm.EventOrderFactChanged,
		SourceService: crmOrderSource,
		SourceVersion: r.version,
		OccurredAt:    r.updated,
		CorrelationID: r.id,
		CausationID:   r.id,
		BusinessRef:   r.business,
		Subject:       crm.EventSubject{Type: string(crm.SubjectCustomer), Ref: r.customer},
		Payload: crm.EventPayload{
			SourceOrderRef: r.id,
			OrderState:     string(state),
			CompletedAt:    completedAt,
			Currency:       r.currency,
			GrossMinor:     r.payable,
			NetMinor:       net,
			RefundedMinor:  r.refunded,
			BranchRef:      r.branch,
			CapabilityType: r.domain,
		},
	})
	if err != nil {
		return err
	}
	// Vendors already see the customer's name on each order; the list shows
	// the same person as "David O." so repeat customers are recognisable
	// without exposing a full name or phone number.
	// A real name replaces a placeholder; a placeholder never replaces a name.
	label := crmCustomerLabel(r.receiver)
	_, err = f.db.Exec(ctx, `UPDATE vendor_customer_profiles SET safe_display_label=$3
		WHERE business_id=$1 AND customer_ref=$2 AND privacy_state<>'REDACTED'
		  AND safe_display_label IS DISTINCT FROM $3
		  AND (safe_display_label IS NULL OR (safe_display_label LIKE 'Customer%' AND $3 NOT LIKE 'Customer%'))`,
		r.business, r.customer, label)
	return err
}

func crmOrderState(r crmOrderRow) (crm.OrderFactState, *time.Time) {
	switch r.status {
	case "DELIVERED", "COMPLETED":
		at := r.updated
		if r.terminal != nil {
			at = *r.terminal
		}
		return crm.OrderCompleted, &at
	case "CANCELLED", "REJECTED":
		return crm.OrderCancelled, nil
	case "REFUNDED", "PARTIALLY_REFUNDED":
		return crm.OrderRefunded, nil
	}
	return crm.OrderUpdated, nil
}

// crmCustomerLabel is "First L." from the receiver name, else the last
// digits of the phone, else plain "Customer".
func crmCustomerLabel(receiver []byte) string {
	var snapshot struct {
		Name  string `json:"receiver_name"`
		Phone string `json:"receiver_phone"`
	}
	_ = json.Unmarshal(receiver, &snapshot)
	if parts := strings.Fields(snapshot.Name); len(parts) > 0 {
		label := parts[0]
		if len(parts) > 1 {
			label += " " + strings.ToUpper(string([]rune(parts[len(parts)-1])[:1])) + "."
		}
		return label
	}
	if digits := strings.TrimSpace(snapshot.Phone); len(digits) >= 4 {
		return "Customer ··" + digits[len(digits)-4:]
	}
	return "Customer"
}
