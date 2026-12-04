package integration_test

import (
	"context"
	"fmt"
	"net/http"
	"sync"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// x1Warehouse is an ACTIVE warehouse with receiving, bin and quarantine
// locations.
type x1Warehouse struct {
	h                   *s51
	pool                *pgxpool.Pool
	org, owner, workerB string
	id, recv, bin, quar string
	sfx                 string
}

func newX1Warehouse(t *testing.T, name string) *x1Warehouse {
	t.Helper()
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, name, "RC-X1W-"+ids.New("r"))
	w := &x1Warehouse{org: org.ID, pool: pool}
	w.owner = seedApprovalMember(t, pool, org.ID, "rol_system_owner", "x1w-owner")
	w.workerB = seedApprovalMember(t, pool, org.ID, "rol_system_operations", "x1w-worker-b")
	branch := seedBranch(t, pool, org.ID, name+" Branch")
	w.h = &s51{t: t, router: section51Router(t, pool), org: org.ID}
	w.sfx = org.ID[len(org.ID)-6:]
	wh := w.h.must(w.owner, http.MethodPost, "/fleet-partner/v1/warehouses", map[string]any{"branchId": branch, "code": "WH-X1-" + w.sfx, "name": "X1 DC", "addressReference": "addr-x1", "timezone": "Africa/Lagos"}, http.StatusCreated)
	w.id = wh["id"].(string)
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_warehouses SET status='ACTIVE' WHERE id=$1`, w.id); err != nil {
		t.Fatal(err)
	}
	for _, l := range [][3]string{{"loc_x1_recv", "RECV", "STAGING"}, {"loc_x1_bin", "BIN-A", "BIN"}, {"loc_x1_quar", "QUAR", "QUARANTINE"}} {
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_storage_locations(id,organization_id,warehouse_id,code,name,location_type)VALUES($1||$4,$2,$3,$5,$5,$6)`, l[0], org.ID, w.id, w.sfx, l[1], l[2]); err != nil {
			t.Fatal(err)
		}
	}
	w.recv, w.bin, w.quar = "loc_x1_recv"+w.sfx, "loc_x1_bin"+w.sfx, "loc_x1_quar"+w.sfx
	return w
}

func (w *x1Warehouse) receipt(number string, draft bool, lines ...map[string]any) map[string]any {
	return w.h.must(w.owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts", map[string]any{
		"warehouseId": w.id, "receiptNumber": number, "sourceType": "SUPPLIER", "sourceReference": "PO-X1",
		"receivingLocationId": w.recv, "quarantineLocationId": w.quar, "draft": draft, "lines": lines}, http.StatusCreated)
}

func (w *x1Warehouse) line(sku string, qty float64) map[string]any {
	return map[string]any{"sku": sku, "ownerType": "ORGANIZATION", "ownerReference": w.org, "unit": "EACH", "expectedQuantity": qty, "putawayLocationId": w.bin}
}

func lineID(receipt map[string]any, i int) string {
	return receipt["lines"].([]any)[i].(map[string]any)["id"].(string)
}

// TestX1_ReceiptDraftSubmit (Section 58.10): a receipt created as a draft
// cannot arrive; POST /warehouse-receipts/{id}/submit moves it to EXPECTED
// with status history and the expected event; submit is refused for a
// non-draft and a draft can still be cancelled. A receipt created without
// the flag starts EXPECTED as before.
func TestX1_ReceiptDraftSubmit(t *testing.T) {
	w := newX1Warehouse(t, "X1 Draft Receipt Co")
	pool := w.pool
	plain := w.receipt("GRN-PLAIN-"+w.sfx, false, w.line("SKU-P", 1))
	if plain["status"] != "EXPECTED" {
		t.Fatalf("plain receipt = %v", plain["status"])
	}
	draft := w.receipt("GRN-DRAFT-"+w.sfx, true, w.line("SKU-D", 4))
	id := draft["id"].(string)
	if draft["status"] != "DRAFT" {
		t.Fatalf("draft receipt = %v", draft["status"])
	}
	base := "/fleet-partner/v1/warehouse-receipts/" + id
	w.h.must(w.owner, http.MethodPost, base+"/arrive", map[string]any{"expectedVersion": ver(draft)}, http.StatusConflict)
	w.h.must(w.owner, http.MethodPost, base+"/submit", map[string]any{"expectedVersion": ver(draft) + 5}, http.StatusConflict)
	submitted := w.h.must(w.owner, http.MethodPost, base+"/submit", map[string]any{"expectedVersion": ver(draft)}, http.StatusOK)
	if submitted["status"] != "EXPECTED" {
		t.Fatalf("submitted = %v", submitted["status"])
	}
	w.h.must(w.owner, http.MethodPost, base+"/submit", map[string]any{"expectedVersion": ver(submitted)}, http.StatusConflict)
	w.h.must(w.owner, http.MethodPost, base+"/arrive", map[string]any{"expectedVersion": ver(submitted)}, http.StatusOK)

	history := w.h.must(w.owner, http.MethodGet, base+"/status-history", nil, http.StatusOK)
	_ = history
	var rows int
	_ = pool.QueryRow(context.Background(), `SELECT count(*) FROM fleet_partner_warehouse_receipt_status_history WHERE receipt_id=$1 AND ((previous_status='' AND new_status='DRAFT') OR (previous_status='DRAFT' AND new_status='EXPECTED' AND command='SUBMIT'))`, id).Scan(&rows)
	if rows != 2 {
		t.Fatalf("draft/submit history rows = %d, want 2", rows)
	}
	for _, event := range []string{"warehouse_receipt.created.v1", "warehouse_receipt.expected.v1"} {
		var n int
		_ = pool.QueryRow(context.Background(), `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type=$2`, id, event).Scan(&n)
		if n != 1 {
			t.Errorf("%s events = %d, want 1", event, n)
		}
	}
	var audits int
	_ = pool.QueryRow(context.Background(), `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1 AND action='warehouse_receipt.expected'`, id).Scan(&audits)
	if audits != 1 {
		t.Fatalf("submit audit rows = %d, want 1", audits)
	}
	// A draft can be cancelled with a reason.
	other := w.receipt("GRN-DRAFT2-"+w.sfx, true, w.line("SKU-D2", 1))
	cancelled := w.h.must(w.owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+other["id"].(string)+"/cancel", map[string]any{"expectedVersion": ver(other), "reason": "order withdrawn"}, http.StatusOK)
	if cancelled["status"] != "CANCELLED" {
		t.Fatalf("cancelled draft = %v", cancelled["status"])
	}
}

// Section 66: WH-001
// TestX1_WH001_ReceiptShortageAndDamage: receiving a shortage, or damaged
// goods, puts the receipt into EXCEPTION with the line's discrepancy open,
// and stock is booked only for the accepted quantity (damaged stock is held
// in quarantine, never available).
func TestX1_WH001_ReceiptShortageAndDamage(t *testing.T) {
	w := newX1Warehouse(t, "X1 WH001 Co")
	pool := w.pool
	r := w.receipt("GRN-WH001-"+w.sfx, false, w.line("SKU-SHORT", 10), w.line("SKU-DMG", 6))
	base := "/fleet-partner/v1/warehouse-receipts/" + r["id"].(string)
	r = w.h.must(w.owner, http.MethodPost, base+"/arrive", map[string]any{"expectedVersion": ver(r)}, http.StatusOK)
	r = w.h.must(w.owner, http.MethodPost, base+"/receive", map[string]any{"expectedVersion": ver(r), "lines": []map[string]any{
		{"lineId": lineID(r, 0), "scannedSku": "SKU-SHORT", "receivedQuantity": 7},
		{"lineId": lineID(r, 1), "scannedSku": "SKU-DMG", "receivedQuantity": 6, "damagedQuantity": 2},
	}}, http.StatusOK)
	if r["status"] != "EXCEPTION" {
		t.Fatalf("receipt after shortage/damage = %v", r["status"])
	}
	for i, l := range r["lines"].([]any) {
		if l.(map[string]any)["discrepancyStatus"] != "OPEN" {
			t.Fatalf("line %d discrepancy = %v", i, l.(map[string]any)["discrepancyStatus"])
		}
	}
	if q, _, st := stockAt(t, pool, w.recv, "SKU-SHORT"); q != 7 || st != "AVAILABLE" {
		t.Fatalf("shortage stock = %v %s, want 7 AVAILABLE", q, st)
	}
	if q, _, st := stockAt(t, pool, w.recv, "SKU-DMG"); q != 4 || st != "AVAILABLE" {
		t.Fatalf("damaged-line accepted stock = %v %s, want 4 AVAILABLE", q, st)
	}
	if q, _, st := stockAt(t, pool, w.quar, "SKU-DMG"); q != 2 || st != "QUARANTINED" {
		t.Fatalf("damaged stock = %v %s, want 2 QUARANTINED", q, st)
	}
	// Put-away cannot start while the exception is open.
	w.h.must(w.owner, http.MethodPost, base+"/complete", map[string]any{"expectedVersion": ver(r)}, http.StatusConflict)
}

// Section 66: WH-002
// TestX1_WH002_PutawayClaimConcurrency: put-away tasks are created by the
// completed receipt (one per accepted line, once), and two workers claiming
// the same task at the same moment -> exactly one wins the lease.
func TestX1_WH002_PutawayClaimConcurrency(t *testing.T) {
	w := newX1Warehouse(t, "X1 WH002 Co")
	pool := w.pool
	r := w.receipt("GRN-WH002-"+w.sfx, false, w.line("SKU-PUT", 5))
	base := "/fleet-partner/v1/warehouse-receipts/" + r["id"].(string)
	r = w.h.must(w.owner, http.MethodPost, base+"/arrive", map[string]any{"expectedVersion": ver(r)}, http.StatusOK)
	r = w.h.must(w.owner, http.MethodPost, base+"/receive", map[string]any{"expectedVersion": ver(r), "lines": []map[string]any{{"lineId": lineID(r, 0), "scannedSku": "SKU-PUT", "receivedQuantity": 5}}}, http.StatusOK)
	r = w.h.must(w.owner, http.MethodPost, base+"/complete", map[string]any{"expectedVersion": ver(r)}, http.StatusOK)
	// Completing again cannot create a second task.
	w.h.must(w.owner, http.MethodPost, base+"/complete", map[string]any{"expectedVersion": ver(r)}, http.StatusConflict)
	var tasks int
	var task string
	if err := pool.QueryRow(context.Background(), `SELECT count(*), max(id) FROM fleet_partner_putaway_tasks WHERE receipt_id=$1`, r["id"]).Scan(&tasks, &task); err != nil || tasks != 1 {
		t.Fatalf("put-away tasks = %d %v", tasks, err)
	}
	workers := []string{w.owner, w.workerB}
	codes := make([]int, len(workers))
	var wg sync.WaitGroup
	start := make(chan struct{})
	for i, member := range workers {
		wg.Add(1)
		go func(i int, member string) {
			defer wg.Done()
			<-start
			codes[i], _ = warehouseIDORCall(t, w.h.router, http.MethodPost, "/fleet-partner/v1/putaway-tasks/"+task+"/claim", w.org, member,
				map[string]any{"clientClaimId": fmt.Sprintf("x1-claim-%d", i)}, map[string]string{"Idempotency-Key": fmt.Sprintf("x1-wh002-%s-%d", task, i)})
		}(i, member)
	}
	close(start)
	wg.Wait()
	won := 0
	for _, c := range codes {
		switch c {
		case http.StatusOK:
			won++
		case http.StatusConflict:
		default:
			t.Fatalf("claim codes = %v", codes)
		}
	}
	if won != 1 {
		t.Fatalf("claims won = %d, want exactly 1 (%v)", won, codes)
	}
	var owner string
	_ = pool.QueryRow(context.Background(), `SELECT lease_owner FROM fleet_partner_putaway_tasks WHERE id=$1`, task).Scan(&owner)
	if (codes[0] == http.StatusOK && owner != w.owner) || (codes[1] == http.StatusOK && owner != w.workerB) {
		t.Fatalf("lease owner %q does not match the winning claim %v", owner, codes)
	}
}

// Section 66: WH-003
// TestX1_WH003_PickReservationConcurrency: several orders reserving the same
// stock line concurrently never over-reserve: the row-locked release admits
// only as many orders as the available quantity covers.
func TestX1_WH003_PickReservationConcurrency(t *testing.T) {
	w := newX1Warehouse(t, "X1 WH003 Co")
	pool := w.pool
	r := w.receipt("GRN-WH003-"+w.sfx, false, w.line("SKU-PICK", 10))
	base := "/fleet-partner/v1/warehouse-receipts/" + r["id"].(string)
	r = w.h.must(w.owner, http.MethodPost, base+"/arrive", map[string]any{"expectedVersion": ver(r)}, http.StatusOK)
	w.h.must(w.owner, http.MethodPost, base+"/receive", map[string]any{"expectedVersion": ver(r), "lines": []map[string]any{{"lineId": lineID(r, 0), "scannedSku": "SKU-PICK", "receivedQuantity": 10}}}, http.StatusOK)
	var item string
	if err := pool.QueryRow(context.Background(), `SELECT id FROM fleet_partner_inventory_items WHERE location_id=$1 AND sku='SKU-PICK'`, w.recv).Scan(&item); err != nil {
		t.Fatal(err)
	}
	const orders = 5 // 5 x 3 = 15 requested against 10 on hand: at most 3 fit
	created := make([]map[string]any, orders)
	for i := range created {
		created[i] = w.h.must(w.owner, http.MethodPost, "/fleet-partner/v1/fulfilment-orders", map[string]any{"warehouseId": w.id, "customerReference": fmt.Sprintf("x1-cust-%d", i), "lines": []map[string]any{{"inventoryItemId": item, "requestedQuantity": 3}}}, http.StatusCreated)
	}
	codes := make([]int, orders)
	var wg sync.WaitGroup
	start := make(chan struct{})
	for i := range created {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			<-start
			codes[i], _ = warehouseIDORCall(t, w.h.router, http.MethodPost, "/fleet-partner/v1/fulfilment-orders/"+created[i]["id"].(string)+"/release", w.org, w.owner,
				map[string]any{"expectedVersion": ver(created[i])}, map[string]string{"Idempotency-Key": fmt.Sprintf("x1-wh003-%d-%s", i, item)})
		}(i)
	}
	close(start)
	wg.Wait()
	won := 0
	for _, c := range codes {
		if c == http.StatusOK {
			won++
		} else if c != http.StatusConflict {
			t.Fatalf("release codes = %v", codes)
		}
	}
	if won != 3 {
		t.Fatalf("releases admitted = %d, want 3 (%v)", won, codes)
	}
	if q, reserved, _ := stockAt(t, pool, w.recv, "SKU-PICK"); q != 10 || reserved != 9 {
		t.Fatalf("on hand %v reserved %v, want 10 / 9", q, reserved)
	}
}
