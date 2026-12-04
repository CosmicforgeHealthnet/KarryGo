package integration_test

import (
	"context"
	"net/http"
	"sync"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	maintenancemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// x1PartsFixture is an asset, a part with stock at one location, and helpers
// for work orders in a given state.
type x1PartsFixture struct {
	*assetLifecycleFixture
	asset assetsmodels.Asset
	part  assetsmodels.Part
}

func newX1PartsFixture(t *testing.T, onHand float64) *x1PartsFixture {
	t.Helper()
	f := &x1PartsFixture{assetLifecycleFixture: newAssetLifecycleFixture(t)}
	ctx := context.Background()
	f.asset = f.asset_(t)
	var err error
	f.part, err = f.svc.SavePart(ctx, f.t, "", 0, assetsmodels.Part{BranchID: f.branch, SKU: "X1-" + ids.New("sku"), Name: "Brake pad", StockUnit: "EACH", ReorderLevel: 0})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.CreateMovement(ctx, f.t, assetsmodels.StockMovement{PartID: f.part.ID, LocationReference: "SHELF-1", MovementType: "RECEIPT", Reason: "initial stock", CorrelationID: ids.New("x1rcpt"), Quantity: onHand}); err != nil {
		t.Fatal(err)
	}
	return f
}

func (f *x1PartsFixture) asset_(t *testing.T) assetsmodels.Asset {
	return f.assetLifecycleFixture.asset(t, "X1-PARTS-"+ids.New("a")[4:10])
}

// workOrder creates a work order and places it in status (setup only).
func (f *x1PartsFixture) workOrder(t *testing.T, status string) string {
	t.Helper()
	w, err := f.svc.CreateWorkOrder(context.Background(), f.t, maintenancemodels.WorkOrder{AssetID: f.asset.ID, SourceType: "MANUAL", SourceReference: ids.New("x1wo"), RequiredWork: "replace brake pads"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.pool.Exec(context.Background(), `UPDATE fleet_partner_work_orders SET status=$2 WHERE id=$1`, w.ID, status); err != nil {
		t.Fatal(err)
	}
	return w.ID
}

func x1Balance(t *testing.T, pool *pgxpool.Pool, partID string) (onHand, reserved float64) {
	t.Helper()
	if err := pool.QueryRow(context.Background(), `SELECT COALESCE(sum(quantity_on_hand),0)::float8, COALESCE(sum(quantity_reserved),0)::float8 FROM fleet_partner_inventory_balances WHERE part_id=$1`, partID).Scan(&onHand, &reserved); err != nil {
		t.Fatal(err)
	}
	return
}

// x1OutstandingMatchesBalance proves the invariant: the balance's reserved
// quantity equals the outstanding quantity of the live reservations.
func x1OutstandingMatchesBalance(t *testing.T, pool *pgxpool.Pool, partID string) {
	t.Helper()
	var outstanding float64
	if err := pool.QueryRow(context.Background(), `SELECT COALESCE(sum(quantity_reserved-quantity_issued-quantity_released),0)::float8 FROM fleet_partner_work_order_part_reservations WHERE part_id=$1`, partID).Scan(&outstanding); err != nil {
		t.Fatal(err)
	}
	if _, reserved := x1Balance(t, pool, partID); reserved != outstanding {
		t.Fatalf("balance reserved %v != outstanding reservations %v", reserved, outstanding)
	}
}

// TestX1_WorkOrderPartReservationLifecycle (spec 57.5): reserving parts for
// a work order raises quantity_reserved (never above on hand minus already
// reserved); reserved stock cannot be taken by a free stock issue; issuing
// moves reserved to consumed with an ISSUE movement against the work order;
// releasing and cancelling the work order return the rest to free stock.
// Every step is audited and emits a catalogued event.
func TestX1_WorkOrderPartReservationLifecycle(t *testing.T) {
	f := newX1PartsFixture(t, 10)
	ctx := context.Background()
	draft := f.workOrder(t, "DRAFT")
	if _, err := f.svc.ReserveWorkOrderPart(ctx, f.t, draft, assetsmodels.ReservePartInput{PartID: f.part.ID, Quantity: 1, LocationReference: "SHELF-1"}); err == nil {
		t.Fatal("a draft work order must not reserve parts")
	}
	wo := f.workOrder(t, "APPROVED")
	if _, err := f.svc.ReserveWorkOrderPart(ctx, f.t, wo, assetsmodels.ReservePartInput{PartID: f.part.ID, Quantity: 11, LocationReference: "SHELF-1"}); appCode(err) != "inventory_insufficient" {
		t.Fatalf("reserving more than on hand = %v", err)
	}
	r, err := f.svc.ReserveWorkOrderPart(ctx, f.t, wo, assetsmodels.ReservePartInput{PartID: f.part.ID, Quantity: 6, LocationReference: "SHELF-1"})
	if err != nil || r.Status != assetsmodels.PartReservationReserved || r.QuantityOutstanding != 6 {
		t.Fatalf("reserve = %+v %v", r, err)
	}
	if onHand, reserved := x1Balance(t, f.pool, f.part.ID); onHand != 10 || reserved != 6 {
		t.Fatalf("balance after reserve = %v / %v, want 10 / 6", onHand, reserved)
	}
	// Free stock is now 4: a reservation of 5 elsewhere is refused.
	other := f.workOrder(t, "IN_PROGRESS")
	if _, err := f.svc.ReserveWorkOrderPart(ctx, f.t, other, assetsmodels.ReservePartInput{PartID: f.part.ID, Quantity: 5, LocationReference: "SHELF-1"}); appCode(err) != "inventory_insufficient" {
		t.Fatalf("reserving beyond free stock = %v", err)
	}
	// A free-stock issue cannot take reserved units either.
	if _, err := f.svc.CreateMovement(ctx, f.t, assetsmodels.StockMovement{PartID: f.part.ID, LocationReference: "SHELF-1", MovementType: "ISSUE", Reason: "walk-in", CorrelationID: ids.New("x1iss"), Quantity: 5}); err == nil {
		t.Fatal("issuing reserved stock as free stock must be refused")
	}
	// Issue is only for work in progress.
	if _, err := f.svc.IssueWorkOrderPart(ctx, f.t, wo, r.ID, assetsmodels.PartReservationAction{Quantity: 2}); err == nil {
		t.Fatal("issue on an APPROVED (not started) work order must be refused")
	}
	if _, err := f.pool.Exec(ctx, `UPDATE fleet_partner_work_orders SET status='IN_PROGRESS' WHERE id=$1`, wo); err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.IssueWorkOrderPart(ctx, f.t, wo, r.ID, assetsmodels.PartReservationAction{Quantity: 7}); err == nil {
		t.Fatal("issuing more than reserved must be refused")
	}
	r, err = f.svc.IssueWorkOrderPart(ctx, f.t, wo, r.ID, assetsmodels.PartReservationAction{Quantity: 2, ExpectedVersion: r.Version})
	if err != nil || r.Status != assetsmodels.PartReservationPartiallyIssued || r.QuantityIssued != 2 || r.QuantityOutstanding != 4 {
		t.Fatalf("issue = %+v %v", r, err)
	}
	if onHand, reserved := x1Balance(t, f.pool, f.part.ID); onHand != 8 || reserved != 4 {
		t.Fatalf("balance after issue = %v / %v, want 8 / 4", onHand, reserved)
	}
	part, _ := f.svc.GetPart(ctx, f.t, f.part.ID)
	if part.CurrentQuantityProjection != 8 {
		t.Fatalf("part projection = %v, want 8", part.CurrentQuantityProjection)
	}
	var issues int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_stock_movements WHERE part_id=$1 AND movement_type='ISSUE' AND work_order_id=$2 AND quantity=2`, f.part.ID, wo).Scan(&issues)
	if issues != 1 {
		t.Fatalf("ISSUE movements against the work order = %d, want 1", issues)
	}
	// Unreserve one unit.
	if r, err = f.svc.ReleaseWorkOrderPart(ctx, f.t, wo, r.ID, assetsmodels.PartReservationAction{Quantity: 1}); err != nil || r.QuantityReleased != 1 || r.QuantityOutstanding != 3 {
		t.Fatalf("release = %+v %v", r, err)
	}
	x1OutstandingMatchesBalance(t, f.pool, f.part.ID)
	// Cancelling the work order releases the rest.
	w, _ := f.svc.GetWorkOrder(ctx, f.t, wo)
	if _, err := f.svc.UpdateWorkOrder(ctx, f.t, wo, "", maintenancemodels.WorkAction{ExpectedVersion: w.Version, Status: "CANCELLED", Reason: "asset sold"}); err != nil {
		t.Fatal(err)
	}
	if onHand, reserved := x1Balance(t, f.pool, f.part.ID); onHand != 8 || reserved != 0 {
		t.Fatalf("balance after cancel = %v / %v, want 8 / 0", onHand, reserved)
	}
	parts, err := f.svc.ListWorkOrderParts(ctx, f.t, wo)
	if err != nil || len(parts) != 1 || parts[0].Status != assetsmodels.PartReservationIssued || parts[0].QuantityIssued != 2 || parts[0].QuantityReleased != 4 {
		t.Fatalf("reservation after cancel = %+v %v", parts, err)
	}
	if _, err := f.svc.ReserveWorkOrderPart(ctx, f.t, wo, assetsmodels.ReservePartInput{PartID: f.part.ID, Quantity: 1, LocationReference: "SHELF-1"}); err == nil {
		t.Fatal("a cancelled work order must not reserve parts")
	}
	x1OutstandingMatchesBalance(t, f.pool, f.part.ID)
	for _, event := range []string{"work_order.part_reserved.v1", "work_order.part_issued.v1", "work_order.part_released.v1"} {
		var n int
		_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type=$2`, r.ID, event).Scan(&n)
		if n == 0 {
			t.Errorf("no %s event", event)
		}
	}
	var audits int
	_ = f.pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE resource_id=$1 AND action LIKE 'work_order.part_%'`, r.ID).Scan(&audits)
	if audits < 4 {
		t.Fatalf("part reservation audit rows = %d, want >= 4", audits)
	}
}

// TestX1_WorkOrderCompletionReleasesParts: completing a work order returns
// unissued reservations to free stock, through the HTTP routes.
func TestX1_WorkOrderCompletionReleasesParts(t *testing.T) {
	f := newX1PartsFixture(t, 4)
	ctx := context.Background()
	router := section18Router(t, f.pool, f.svc)
	owner := seedApprovalMember(t, f.pool, f.org, "rol_system_owner", "x1-parts-owner")
	wo := f.workOrder(t, "IN_PROGRESS")
	code, res := section18Call(t, router, "POST", "/maintenance/work-orders/"+wo+"/parts", f.org, owner, map[string]any{"partId": f.part.ID, "quantity": 3, "locationReference": "SHELF-1"}, 0)
	if code != http.StatusCreated || res["status"] != assetsmodels.PartReservationReserved {
		t.Fatalf("reserve route = %d %v", code, res)
	}
	reservation := res["id"].(string)
	code, res = section18Call(t, router, "POST", "/maintenance/work-orders/"+wo+"/parts/"+reservation+"/issue", f.org, owner, map[string]any{"quantity": 1}, 0)
	if code != http.StatusOK || res["status"] != assetsmodels.PartReservationPartiallyIssued {
		t.Fatalf("issue route = %d %v", code, res)
	}
	if code, list := section18Call(t, router, "GET", "/maintenance/work-orders/"+wo+"/parts", f.org, owner, nil, 0); code != http.StatusOK || list == nil {
		t.Fatalf("list route = %d", code)
	}
	w, _ := f.svc.GetWorkOrder(ctx, f.t, wo)
	if _, err := f.svc.UpdateWorkOrder(ctx, f.t, wo, "COMPLETE", maintenancemodels.WorkAction{ExpectedVersion: w.Version}); err != nil {
		t.Fatal(err)
	}
	if onHand, reserved := x1Balance(t, f.pool, f.part.ID); onHand != 3 || reserved != 0 {
		t.Fatalf("balance after completion = %v / %v, want 3 / 0", onHand, reserved)
	}
	x1OutstandingMatchesBalance(t, f.pool, f.part.ID)
}

// Section 66: MNT-002
// TestX1_MNT002_PartsStockConcurrency: two work orders racing for the final
// unit never drive stock negative: exactly one reservation succeeds and the
// other gets inventory_insufficient (a backorder); likewise two concurrent
// free-stock issues of the last unit -> exactly one succeeds.
func TestX1_MNT002_PartsStockConcurrency(t *testing.T) {
	f := newX1PartsFixture(t, 1)
	ctx := context.Background()
	orders := []string{f.workOrder(t, "IN_PROGRESS"), f.workOrder(t, "IN_PROGRESS")}
	errs := make([]error, len(orders))
	var wg sync.WaitGroup
	start := make(chan struct{})
	for i, wo := range orders {
		wg.Add(1)
		go func(i int, wo string) {
			defer wg.Done()
			<-start
			_, errs[i] = f.svc.ReserveWorkOrderPart(ctx, f.t, wo, assetsmodels.ReservePartInput{PartID: f.part.ID, Quantity: 1, LocationReference: "SHELF-1"})
		}(i, wo)
	}
	close(start)
	wg.Wait()
	ok, backordered := 0, 0
	for _, err := range errs {
		switch {
		case err == nil:
			ok++
		case appCode(err) == "inventory_insufficient":
			backordered++
		default:
			t.Fatalf("unexpected reservation error: %v", err)
		}
	}
	if ok != 1 || backordered != 1 {
		t.Fatalf("reservations ok=%d backordered=%d, want 1/1", ok, backordered)
	}
	if onHand, reserved := x1Balance(t, f.pool, f.part.ID); onHand != 1 || reserved != 1 {
		t.Fatalf("balance = %v / %v, want 1 / 1", onHand, reserved)
	}
	x1OutstandingMatchesBalance(t, f.pool, f.part.ID)

	// Free-stock path: a second part with one unit, two concurrent ISSUE
	// movements for two work orders.
	g := newX1PartsFixtureOnPool(t, f, 1)
	errs = make([]error, len(orders))
	start = make(chan struct{})
	for i, wo := range orders {
		wg.Add(1)
		go func(i int, wo string) {
			defer wg.Done()
			<-start
			_, errs[i] = f.svc.CreateMovement(ctx, f.t, assetsmodels.StockMovement{PartID: g.ID, LocationReference: "SHELF-1", MovementType: "ISSUE", Reason: "repair", WorkOrderID: wo, CorrelationID: ids.New("x1race"), Quantity: 1})
		}(i, wo)
	}
	close(start)
	wg.Wait()
	ok = 0
	for _, err := range errs {
		if err == nil {
			ok++
		}
	}
	if ok != 1 {
		t.Fatalf("concurrent final-unit issues succeeded = %d, want 1 (%v)", ok, errs)
	}
	if onHand, _ := x1Balance(t, f.pool, g.ID); onHand != 0 {
		t.Fatalf("on hand after the race = %v, want 0", onHand)
	}
}

// newX1PartsFixtureOnPool adds a second part with stock to an existing
// fixture (one database lock per test).
func newX1PartsFixtureOnPool(t *testing.T, f *x1PartsFixture, onHand float64) assetsmodels.Part {
	t.Helper()
	ctx := context.Background()
	p, err := f.svc.SavePart(ctx, f.t, "", 0, assetsmodels.Part{BranchID: f.branch, SKU: "X1-" + ids.New("sku"), Name: "Filter", StockUnit: "EACH"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.svc.CreateMovement(ctx, f.t, assetsmodels.StockMovement{PartID: p.ID, LocationReference: "SHELF-1", MovementType: "RECEIPT", Reason: "initial stock", CorrelationID: ids.New("x1rcpt"), Quantity: onHand}); err != nil {
		t.Fatal(err)
	}
	return p
}
