package integration_test

import (
	"context"
	"testing"

	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
)

// TestW3InventoryBalancesFollowStockMovements covers spec 57.5
// inventory_locations / inventory_balances: every stock movement updates
// its location's balance in the same transaction, a location can never go
// negative even when the part total could, and balances sum to the part
// projection.
func TestW3InventoryBalancesFollowStockMovements(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	part, e := f.svc.SavePart(ctx, f.t, "", 0, assetsmodels.Part{BranchID: f.branch, SKU: "W3-PAD", Name: "Brake pad", StockUnit: "EA", ReorderLevel: 1})
	if e != nil {
		t.Fatal(e)
	}
	move := func(location, kind string, qty float64, key string) error {
		_, err := f.svc.CreateMovement(ctx, f.t, assetsmodels.StockMovement{PartID: part.ID, LocationReference: location, MovementType: kind, Quantity: qty, Reason: "w3", CorrelationID: key})
		return err
	}
	for _, step := range []struct {
		location, kind string
		qty            float64
	}{{"MAIN", "RECEIPT", 10}, {"MAIN", "TRANSFER_OUT", 4}, {"SHELF-2", "TRANSFER_IN", 4}} {
		if e := move(step.location, step.kind, step.qty, "w3-"+step.location+step.kind); e != nil {
			t.Fatalf("%s %s: %v", step.kind, step.location, e)
		}
	}
	// The part holds 10, but SHELF-2 holds only 4.
	if e := move("SHELF-2", "ISSUE", 5, "w3-over-issue"); appStatus(e) != 409 {
		t.Fatalf("over-issue from one location = %v", e)
	}
	if e := move("SHELF-2", "ISSUE", 4, "w3-issue"); e != nil {
		t.Fatal(e)
	}
	balance := func(code string) float64 {
		var q float64
		if err := f.pool.QueryRow(ctx, `SELECT b.quantity_on_hand FROM fleet_partner_inventory_balances b JOIN fleet_partner_inventory_locations l ON l.id=b.inventory_location_id WHERE b.part_id=$1 AND l.code=$2 AND l.branch_id=$3`, part.ID, code, f.branch).Scan(&q); err != nil {
			t.Fatalf("balance %s: %v", code, err)
		}
		return q
	}
	if balance("MAIN") != 6 || balance("SHELF-2") != 0 {
		t.Fatalf("balances MAIN=%v SHELF-2=%v", balance("MAIN"), balance("SHELF-2"))
	}
	var sum float64
	_ = f.pool.QueryRow(ctx, `SELECT COALESCE(sum(quantity_on_hand),0) FROM fleet_partner_inventory_balances WHERE part_id=$1`, part.ID).Scan(&sum)
	reloaded, _ := f.svc.GetPart(ctx, f.t, part.ID)
	if sum != reloaded.CurrentQuantityProjection || sum != 6 {
		t.Fatalf("balances sum %v, projection %v", sum, reloaded.CurrentQuantityProjection)
	}
	if _, e := f.pool.Exec(ctx, `UPDATE fleet_partner_inventory_balances SET quantity_on_hand=-1 WHERE part_id=$1`, part.ID); e == nil {
		t.Fatal("a negative balance was stored")
	}
}
