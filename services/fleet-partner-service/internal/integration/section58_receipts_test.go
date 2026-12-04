package integration_test

import (
	"context"
	"net/http"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// TestSection58_ReceiptHistoryAndDirectReceiptAggregate covers 58.10: every
// receipt move is in the append-only status history, a refused move leaves
// no history, and the legacy direct-stock receipt route creates a receipt
// aggregate walked to COMPLETED.
func TestSection58_ReceiptHistoryAndDirectReceiptAggregate(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "S58 Receipt Co", "RC-S58R-"+ids.New("r"))
	router := section51Router(t, pool)
	owner := seedApprovalMember(t, pool, org.ID, "rol_system_owner", "s58r-owner")
	branch := seedBranch(t, pool, org.ID, "S58 Receipt Branch")
	h := &s51{t: t, router: router, org: org.ID}
	wh := h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouses", map[string]any{"branchId": branch, "code": "WH-S58R", "name": "S58 DC", "addressReference": "addr", "timezone": "Africa/Lagos"}, http.StatusCreated)
	warehouseID := wh["id"].(string)
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_warehouses SET status='ACTIVE' WHERE id=$1`, warehouseID); err != nil {
		t.Fatal(err)
	}
	recv := "loc_s58r_" + org.ID[len(org.ID)-6:]
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_storage_locations(id,organization_id,warehouse_id,code,name,location_type)VALUES($1,$2,$3,'RECV','RECV','STAGING')`, recv, org.ID, warehouseID); err != nil {
		t.Fatal(err)
	}
	receipt := h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts", map[string]any{
		"warehouseId": warehouseID, "receiptNumber": "GRN-S58", "sourceType": "SUPPLIER", "receivingLocationId": recv,
		"lines": []map[string]any{{"sku": "SKU-S58", "ownerType": "ORGANIZATION", "ownerReference": org.ID, "unit": "EACH", "expectedQuantity": 2}}}, http.StatusCreated)
	id := receipt["id"].(string)
	receipt = h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+id+"/arrive", map[string]any{"expectedVersion": ver(receipt)}, http.StatusOK)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+id+"/cancel", map[string]any{"expectedVersion": ver(receipt), "reason": "late"}, http.StatusConflict)
	code, body := h.call(owner, http.MethodGet, "/fleet-partner/v1/warehouse-receipts/"+id+"/status-history", nil)
	if code != http.StatusOK {
		t.Fatalf("history = %d %v", code, body)
	}
	if n := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_warehouse_receipt_status_history WHERE receipt_id=$1`, id); n != 2 {
		t.Fatalf("history rows = %d, want 2 (create, arrive)", n)
	}
	if _, err := pool.Exec(ctx, `DELETE FROM fleet_partner_warehouse_receipt_status_history WHERE receipt_id=$1`, id); err == nil {
		t.Fatal("receipt status history must be append-only")
	}

	// Legacy direct-stock receipt goes through the aggregate. The handler
	// uses the Idempotency-Key as the receipt correlation id.
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", map[string]any{
		"warehouseId": warehouseID, "locationId": recv, "ownerType": "ORGANIZATION", "ownerReference": org.ID,
		"sku": "SKU-DIRECT", "unit": "EACH", "quantity": 4}, http.StatusCreated)
	var status string
	var direct string
	if err := pool.QueryRow(ctx, `SELECT id,status FROM fleet_partner_warehouse_receipts WHERE organization_id=$1 AND receipt_number LIKE 'DIRECT-%'`, org.ID).Scan(&direct, &status); err != nil || status != "COMPLETED" {
		t.Fatalf("direct receipt aggregate = %s %v", status, err)
	}
	if n := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_warehouse_receipt_status_history WHERE receipt_id=$1`, direct); n != 4 {
		t.Fatalf("direct receipt history rows = %d, want 4", n)
	}
	if n := countWhere(t, pool, `SELECT count(*) FROM fleet_partner_warehouse_receipt_lines WHERE receipt_id=$1 AND status='RECEIVED' AND accepted_quantity=4`, direct); n != 1 {
		t.Fatalf("direct receipt line rows = %d", n)
	}
}
