package integration_test

import (
	"context"
	"net/http"
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// W4 (Section 59): the inventory item master (POST/GET /inventory-items) and
// the receiving rules it imposes on SKUs that have one.
func TestW4InventoryItemMaster(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W4 Item Master Co", "RC-W4I-"+ids.New("r"))
	other := createOrganization(t, pool, "W4 Item Other Co", "RC-W4IO-"+ids.New("r"))
	router := section51Router(t, pool)
	owner := seedApprovalMember(t, pool, org.ID, "rol_system_owner", "w4i-owner")
	noRole := seedApprovalMember(t, pool, org.ID, "", "w4i-norole")
	outsider := seedApprovalMember(t, pool, other.ID, "rol_system_owner", "w4i-outsider")
	h := &s51{t: t, router: router, org: org.ID}
	customer := "cus_" + org.ID[len(org.ID)-8:]

	// Validation and permission.
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory-items", map[string]any{"sku": "X"}, http.StatusUnprocessableEntity)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory-items", map[string]any{"ownerType": "CUSTOMER", "ownerReference": customer, "sku": "BAD", "name": "Bad", "unit": "EACH", "itemType": "ROCKET"}, http.StatusUnprocessableEntity)
	h.must(noRole, http.MethodPost, "/fleet-partner/v1/inventory-items", map[string]any{"ownerType": "CUSTOMER", "ownerReference": customer, "sku": "VAX", "name": "Vaccine", "unit": "VIAL"}, http.StatusForbidden)

	vaccine := h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory-items", map[string]any{
		"ownerType": "CUSTOMER", "ownerReference": customer, "sku": "VAX", "name": "Vaccine", "unit": "VIAL",
		"itemType": "TEMPERATURE_CONTROLLED", "lotTracking": true, "expiryTracking": true,
		"handlingRules": map[string]any{"temperatureMinC": 2, "temperatureMaxC": 8}}, http.StatusCreated)
	if vaccine["status"] != "ACTIVE" || vaccine["lotTracking"] != true || vaccine["itemType"] != "TEMPERATURE_CONTROLLED" {
		t.Fatalf("created item = %v", vaccine)
	}
	vaccineID := vaccine["id"].(string)
	laptop := h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory-items", map[string]any{
		"ownerType": "CUSTOMER", "ownerReference": customer, "sku": "LAPTOP", "name": "Laptop", "unit": "EACH",
		"itemType": "HIGH_VALUE", "serialTracking": true}, http.StatusCreated)
	// SKU unique per organization and owner; the same SKU for another owner is fine.
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory-items", map[string]any{"ownerType": "CUSTOMER", "ownerReference": customer, "sku": "VAX", "name": "Again", "unit": "VIAL"}, http.StatusConflict)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory-items", map[string]any{"ownerType": "CUSTOMER", "ownerReference": customer + "-2", "sku": "VAX", "name": "Other owner", "unit": "VIAL"}, http.StatusCreated)
	if n := rowsOutboxCount(t, pool, vaccineID, "inventory_item.created.v1"); n != 1 {
		t.Fatalf("created events = %d", n)
	}
	if n := rowsAuditCount(t, pool, org.ID, vaccineID); n != 1 {
		t.Fatalf("audit records = %d", n)
	}

	// Reads: list with filters and cursor paging, get, tenant isolation.
	code, list := h.call(owner, http.MethodGet, "/fleet-partner/v1/inventory-items?ownerReference="+customer+"&limit=1", nil)
	if code != 200 || len(list["data"].([]any)) != 1 {
		t.Fatalf("list page = %d %v", code, list)
	}
	next, _ := list["meta"].(map[string]any)["nextCursor"].(string)
	if next == "" {
		t.Fatalf("expected a next cursor: %v", list)
	}
	code, page2 := h.call(owner, http.MethodGet, "/fleet-partner/v1/inventory-items?ownerReference="+customer+"&limit=1&cursor="+next, nil)
	if code != 200 || len(page2["data"].([]any)) != 1 || page2["data"].([]any)[0].(map[string]any)["id"] == list["data"].([]any)[0].(map[string]any)["id"] {
		t.Fatalf("second page = %d %v", code, page2)
	}
	code, filtered := h.call(owner, http.MethodGet, "/fleet-partner/v1/inventory-items?itemType=high_value", nil)
	if code != 200 || len(filtered["data"].([]any)) != 1 || filtered["data"].([]any)[0].(map[string]any)["id"] != laptop["id"] {
		t.Fatalf("itemType filter = %d %v", code, filtered)
	}
	h.must(owner, http.MethodGet, "/fleet-partner/v1/inventory-items/"+vaccineID, nil, http.StatusOK)
	if code, _ := warehouseIDORCall(t, router, http.MethodGet, "/fleet-partner/v1/inventory-items/"+vaccineID, other.ID, outsider, nil, nil); code != http.StatusNotFound {
		t.Fatalf("cross-tenant get = %d", code)
	}
	if code, out := warehouseIDORCall(t, router, http.MethodGet, "/fleet-partner/v1/inventory-items", other.ID, outsider, nil, nil); code != 200 || len(out["data"].([]any)) != 0 {
		t.Fatalf("cross-tenant list = %d %v", code, out)
	}

	// Receiving respects the master.
	branch := seedBranch(t, pool, org.ID, "W4 Item Branch")
	wh := h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouses", map[string]any{"branchId": branch, "code": "WH-W4I", "name": "W4 DC", "addressReference": "addr", "timezone": "Africa/Lagos"}, http.StatusCreated)
	warehouseID := wh["id"].(string)
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_warehouses SET status='ACTIVE' WHERE id=$1`, warehouseID); err != nil {
		t.Fatal(err)
	}
	sfx := org.ID[len(org.ID)-6:]
	recv := "loc_w4i_recv" + sfx
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_storage_locations(id,organization_id,warehouse_id,code,name,location_type)VALUES($1,$2,$3,'RECV','RECV','STAGING')`, recv, org.ID, warehouseID); err != nil {
		t.Fatal(err)
	}
	receipt := func(extra map[string]any) map[string]any {
		body := map[string]any{"warehouseId": warehouseID, "locationId": recv, "ownerType": "CUSTOMER", "ownerReference": customer, "sku": "VAX", "unit": "VIAL", "quantity": 10}
		for k, v := range extra {
			body[k] = v
		}
		return body
	}
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", receipt(map[string]any{"expiryAt": "2027-06-01T00:00:00Z"}), http.StatusUnprocessableEntity) // lot missing
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", receipt(map[string]any{"lotReference": "LOT-1"}), http.StatusUnprocessableEntity)            // expiry missing
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", receipt(map[string]any{"lotReference": "LOT-1", "expiryAt": "2027-06-01T00:00:00Z", "unit": "BOX"}), http.StatusUnprocessableEntity)
	stock := h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", receipt(map[string]any{"lotReference": "LOT-1", "expiryAt": "2027-06-01T00:00:00Z"}), http.StatusCreated)
	if stock["itemDefinitionId"] != vaccineID {
		t.Fatalf("received stock does not reference its master: %v", stock)
	}
	// A SKU with no master is received exactly as before.
	plain := h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", receipt(map[string]any{"sku": "NO-MASTER"}), http.StatusCreated)
	if _, linked := plain["itemDefinitionId"]; linked {
		t.Fatalf("stock without a master got a master reference: %v", plain)
	}
	// Serial tracking: one unit per serial, serial required.
	serialBody := receipt(map[string]any{"sku": "LAPTOP", "unit": "EACH", "quantity": 1})
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", serialBody, http.StatusUnprocessableEntity)
	serialBody["serialReference"], serialBody["quantity"] = "SN-1", 2
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", serialBody, http.StatusUnprocessableEntity)
	serialBody["quantity"] = 1
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", serialBody, http.StatusCreated)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", serialBody, http.StatusConflict) // same serial again

	// The receipt aggregate applies the same rules to its expected lines.
	h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts", map[string]any{
		"warehouseId": warehouseID, "receiptNumber": "GRN-W4-BAD-" + sfx, "sourceType": "CUSTOMER", "receivingLocationId": recv,
		"lines": []map[string]any{{"sku": "VAX", "ownerType": "CUSTOMER", "ownerReference": customer, "unit": "VIAL", "expectedQuantity": 5, "lotReference": "LOT-2"}}}, http.StatusUnprocessableEntity)
	grn := h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts", map[string]any{
		"warehouseId": warehouseID, "receiptNumber": "GRN-W4-" + sfx, "sourceType": "CUSTOMER", "receivingLocationId": recv,
		"lines": []map[string]any{{"sku": "VAX", "ownerType": "CUSTOMER", "ownerReference": customer, "unit": "VIAL", "expectedQuantity": 5, "lotReference": "LOT-2", "expiryAt": "2027-09-01T00:00:00Z"}}}, http.StatusCreated)
	line := grn["lines"].([]any)[0].(map[string]any)
	if line["itemDefinitionId"] != vaccineID || line["expiryAt"] == nil {
		t.Fatalf("receipt line = %v", line)
	}
	grn = h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+grn["id"].(string)+"/arrive", map[string]any{"expectedVersion": ver(grn)}, http.StatusOK)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+grn["id"].(string)+"/receive", map[string]any{"expectedVersion": ver(grn), "lines": []map[string]any{{"lineId": line["id"], "scannedSku": "VAX", "receivedQuantity": 5}}}, http.StatusOK)
	var definition string
	var expiry *string
	if err := pool.QueryRow(ctx, `SELECT COALESCE(item_definition_id,''),to_char(expiry_at AT TIME ZONE 'UTC','YYYY-MM-DD') FROM fleet_partner_inventory_items WHERE organization_id=$1 AND sku='VAX' AND lot_reference='LOT-2'`, org.ID).Scan(&definition, &expiry); err != nil {
		t.Fatal(err)
	}
	if definition != vaccineID || expiry == nil || *expiry != "2027-09-01" {
		t.Fatalf("aggregate-received stock: definition=%q expiry=%v", definition, expiry)
	}

	// An inactive master stops receiving.
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_inventory_item_definitions SET status='INACTIVE' WHERE id=$1`, vaccineID); err != nil {
		t.Fatal(err)
	}
	h.must(owner, http.MethodPost, "/fleet-partner/v1/inventory/receipts", receipt(map[string]any{"lotReference": "LOT-3", "expiryAt": "2027-06-01T00:00:00Z"}), http.StatusConflict)
}
