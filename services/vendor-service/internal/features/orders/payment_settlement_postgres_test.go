package orders

import (
	"context"
	"testing"
	"time"
)

func TestTerminalSettlementRecordsImmutableEvidencePostgres(t *testing.T) {
	pool := confidenceETATestPool(t)
	ctx := context.Background()
	parent, child, customer, _ := seedAdministrativeOrder(t, pool)
	if _, err := pool.Exec(ctx, `UPDATE commerce_parent_orders SET customer_approved_total_minor=1000,max_authorized_total_minor=1000,product_subtotal_minor=1000 WHERE id=$1`, parent); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `UPDATE commerce_vendor_orders SET product_subtotal_minor=1000,max_product_subtotal_minor=1000,customer_payable_minor=1000,vendor_payable_minor=1000 WHERE id=$1`, child); err != nil {
		t.Fatal(err)
	}
	store := NewStore(pool)
	order, err := store.GetParent(ctx, customer, parent)
	if err != nil {
		t.Fatal(err)
	}
	binding, err := BindingFor(order)
	if err != nil {
		t.Fatal(err)
	}
	legs, err := PlanPaymentLegs(order)
	if err != nil {
		t.Fatal(err)
	}
	op, _, err := store.EnsureOperation(ctx, order, binding, legs, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	if len(op.Legs) != 1 {
		t.Fatalf("unexpected legs: %d", len(op.Legs))
	}
	leg := op.Legs[0]
	if _, err = store.RecordLegResult(ctx, leg.ID, LegResult{Reference: "isolated-wallet-reference", IntentID: "isolated-wallet-intent", Status: "HELD", AmountKobo: 1000}, "", time.Now()); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ {
		if _, err = store.RecordLegSettled(ctx, leg.ID, 1000, time.Now()); err != nil {
			t.Fatal(err)
		}
	}
	var status string
	var settled int64
	if err = pool.QueryRow(ctx, `SELECT status,settled_minor FROM commerce_payment_legs WHERE id=$1`, leg.ID).Scan(&status, &settled); err != nil {
		t.Fatal(err)
	}
	if status != "SETTLED" || settled != 1000 {
		t.Fatalf("settlement missing: %s %d", status, settled)
	}
	var count int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM commerce_payment_events WHERE payment_leg_id=$1 AND action='commerce.payment.leg_settled'`, leg.ID).Scan(&count); err != nil || count != 1 {
		t.Fatalf("duplicate or missing evidence: %d %v", count, err)
	}
	if _, err = pool.Exec(ctx, `UPDATE commerce_payment_events SET authority_detail='rewrite' WHERE payment_leg_id=$1`, leg.ID); err == nil {
		t.Fatal("immutable evidence was rewritten")
	}
}
