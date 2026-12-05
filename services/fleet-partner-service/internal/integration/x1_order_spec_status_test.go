package integration_test

import (
	"context"
	"testing"

	ordersmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/models"
	ordersusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/usecases"
)

// TestX1_OrderSpecStatusStored (Section 58.5): the Section 58.5 state is
// stored (spec_status, migration 000144) and equals the released specStatus
// mapping for every stored status; reads return it and the list filters on
// it.
func TestX1_OrderSpecStatusStored(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()
	order := f.confirmedOrder(t, "X1SpecCo")
	got, err := f.orders.Get(ctx, f.tenant, order.ID)
	if err != nil || got.SpecStatus != "READY_FOR_DISPATCH" || got.SpecStatus != ordersmodels.SpecStatus(got.Status) {
		t.Fatalf("stored spec status = %q (status %s) err=%v", got.SpecStatus, got.Status, err)
	}

	// Every stored status maps exactly as the released derivation does. The
	// status is placed raw inside a rolled-back transaction: this checks the
	// generated column, not the matrix.
	statuses := []string{ordersmodels.StatusDraft, ordersmodels.StatusAwaitingApproval, ordersmodels.StatusConfirmed,
		ordersmodels.StatusPlanned, ordersmodels.StatusAssigned, ordersmodels.StatusExecutionRequested,
		ordersmodels.StatusInProgress, ordersmodels.StatusCompleted, ordersmodels.StatusCancelled,
		ordersmodels.StatusFailed, ordersmodels.StatusPartiallyCompleted}
	tx, err := f.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	if _, err := tx.Exec(ctx, `SET LOCAL session_replication_role = replica`); err != nil {
		t.Fatal(err)
	}
	for _, status := range statuses {
		var stored string
		if err := tx.QueryRow(ctx, `UPDATE fleet_partner_private_orders SET status=$2 WHERE id=$1 RETURNING spec_status`, order.ID, status).Scan(&stored); err != nil {
			t.Fatalf("%s: %v", status, err)
		}
		if want := ordersmodels.SpecStatus(status); stored != want {
			t.Errorf("status %s: stored spec_status %q, derived %q", status, stored, want)
		}
	}
	if err := tx.Rollback(ctx); err != nil {
		t.Fatal(err)
	}

	// The list filters on the stored state.
	ready, _, err := f.orders.List(ctx, f.tenant, ordersusecases.ListInput{SpecStatus: "READY_FOR_DISPATCH", Limit: 50})
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, o := range ready {
		if o.SpecStatus != "READY_FOR_DISPATCH" {
			t.Fatalf("filtered list returned %s", o.SpecStatus)
		}
		found = found || o.ID == order.ID
	}
	if !found {
		t.Fatal("the confirmed order is READY_FOR_DISPATCH and must be listed")
	}
	none, _, err := f.orders.List(ctx, f.tenant, ordersusecases.ListInput{SpecStatus: "IN_EXECUTION", Limit: 50})
	if err != nil {
		t.Fatal(err)
	}
	for _, o := range none {
		if o.ID == order.ID {
			t.Fatal("a READY_FOR_DISPATCH order must not be listed as IN_EXECUTION")
		}
	}
}
