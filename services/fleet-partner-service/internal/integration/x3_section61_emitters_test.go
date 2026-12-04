package integration_test

import (
	"context"
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	approvalmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/models"
	approvalusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/usecases"
	assetsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	bulkmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/bulkimports/models"
	crmmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
	crmrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/repositories"
	crmusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/usecases"
	dispatchmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/dispatch/models"
	exportsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/models"
	exportsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/repositories"
	exportsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/usecases"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	inspectionsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/inspections/models"
	orgusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/usecases"
	trackingmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/tracking/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// X3: every Section 61 event Fleet can produce is written by the transition
// that causes it, in its transaction. These tests drive the real usecases
// against PostgreSQL and read the outbox's section61_event_type column (the
// name every consumer sees, ADR-013/ADR-019).

// x3WireCount counts outbox rows for an aggregate carrying a Section 61 name.
func x3WireCount(t *testing.T, pool *pgxpool.Pool, aggregateID, wire string) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(), `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND section61_event_type=$2`, aggregateID, wire).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

// x3RequireWire fails unless each Section 61 name was written at least once
// for the organization.
func x3RequireWire(t *testing.T, pool *pgxpool.Pool, organizationID string, wires ...string) {
	t.Helper()
	for _, wire := range wires {
		var n int
		if err := pool.QueryRow(context.Background(), `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1 AND section61_event_type=$2`, organizationID, wire).Scan(&n); err != nil {
			t.Fatal(err)
		}
		if n == 0 {
			t.Errorf("no %s event was written for organization %s", wire, organizationID)
		}
	}
}

func TestX3BranchActivatedAndDeactivated(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "X3 Branch Co", "RC-X3-BRN")
	seedBranch(t, pool, org.ID, "X3 Keep")
	branch := seedBranch(t, pool, org.ID, "X3 Toggle")
	svc := section58OrgService(pool)
	actor := tenant.Context{OrganizationID: org.ID, ActorType: tenant.ActorTypeOrganizationUser, ActorID: "x3-admin"}

	if _, err := svc.UpdateBranch(ctx, orgusecases.BranchInput{Tenant: actor, BranchID: branch, Status: "INACTIVE"}); err != nil {
		t.Fatalf("deactivate: %v", err)
	}
	if n := x3WireCount(t, pool, branch, "branch.deactivated"); n != 1 {
		t.Fatalf("branch.deactivated = %d, want 1", n)
	}
	// An edit that leaves the status alone announces only branch.updated.
	if _, err := svc.UpdateBranch(ctx, orgusecases.BranchInput{Tenant: actor, BranchID: branch, Name: "X3 Renamed"}); err != nil {
		t.Fatalf("rename: %v", err)
	}
	if _, err := svc.UpdateBranch(ctx, orgusecases.BranchInput{Tenant: actor, BranchID: branch, Status: "ACTIVE"}); err != nil {
		t.Fatalf("activate: %v", err)
	}
	if n := x3WireCount(t, pool, branch, "branch.activated"); n != 1 {
		t.Fatalf("branch.activated = %d, want 1", n)
	}
	if n := x3WireCount(t, pool, branch, "branch.deactivated"); n != 1 {
		t.Fatalf("a rename must not announce a lifecycle change; deactivated = %d", n)
	}
}

func TestX3ApprovalDecisionsTravelUnderTheirSpecNames(t *testing.T) {
	f := newApprovalFixture(t, "X3 Approval Co", "RC-X3-APR")
	ctx := context.Background()
	approved := f.request(t, map[string]any{"reason": "x3-approve"}, "x3-approve")
	approver := seedApprovalMember(t, f.pool, f.orgID, "rol_system_admin", "x3-approver")
	if _, err := f.service.Decide(ctx, approvalusecases.DecideInput{Actor: f.actor(approver), ApprovalRequestID: approved.ID,
		Decision: approvalmodels.DecisionApproved, ClientDecisionID: "x3-dec-1"}); err != nil {
		t.Fatalf("approve: %v", err)
	}
	if n := x3WireCount(t, f.pool, approved.ID, "approval.approved"); n != 1 {
		t.Fatalf("approval.approved = %d, want 1", n)
	}
	var decision string
	if err := f.pool.QueryRow(ctx, `SELECT payload->'payload'->>'decision' FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization.approval.decided.v1'`, approved.ID).Scan(&decision); err != nil || decision != approvalmodels.DecisionApproved {
		t.Fatalf("decided payload decision = %q, %v", decision, err)
	}

	rejected := f.request(t, map[string]any{"reason": "x3-reject"}, "x3-reject")
	if _, err := f.service.Decide(ctx, approvalusecases.DecideInput{Actor: f.actor(approver), ApprovalRequestID: rejected.ID,
		Decision: approvalmodels.DecisionRejected, Reason: "not now"}); err != nil {
		t.Fatalf("reject: %v", err)
	}
	if n := x3WireCount(t, f.pool, rejected.ID, "approval.rejected"); n != 1 {
		t.Fatalf("approval.rejected = %d, want 1", n)
	}
}

func TestX3ExportLifecycleEvents(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "X3 Export Co", "RC-X3-EXP")
	member := seedApprovalMember(t, pool, org.ID, "rol_system_owner", "x3-exporter")
	exporter := &fakeExporter{rows: [][]string{{"1", "a"}}}
	service := exportsusecases.NewService(exportsusecases.Options{
		Pool: pool, Repository: exportsrepos.NewRepository(pool),
		Events:    events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		Exporters: map[string]exportsusecases.Exporter{exporter.Type(): exporter}, Media: newFakeExportMedia(),
		Metrics: observability.NewMetrics(),
		Flags:   exportsusecases.Flags{Enabled: true, WritesEnabled: true, WorkerEnabled: true},
		MaxRows: 10, RetentionTTL: time.Hour, Now: time.Now,
	})
	job, err := service.RequestExport(ctx, exportsusecases.RequestExportInput{
		Actor:      tenant.Context{OrganizationID: org.ID, OrganizationUserID: member, ActorType: tenant.ActorTypeOrganizationUser, ActorID: member},
		ExportType: exportsmodels.TypeOrders, Format: exportsmodels.FormatCSV, IdempotencyKey: "x3-export",
	})
	if err != nil {
		t.Fatalf("request: %v", err)
	}
	if n := x3WireCount(t, pool, job.ID, "export.requested"); n != 1 {
		t.Fatalf("export.requested = %d, want 1", n)
	}
	if _, err := service.RunGenerationPass(ctx, exportsusecases.WorkerConfig{Owner: "x3-export-worker"}); err != nil {
		t.Fatalf("generate: %v", err)
	}
	if n := x3WireCount(t, pool, job.ID, "export.completed"); n != 1 {
		t.Fatalf("export.completed = %d, want 1", n)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_export_jobs SET expires_at=now()-interval '1 minute' WHERE id=$1`, job.ID); err != nil {
		t.Fatal(err)
	}
	if expired, err := service.RunExpiryPass(ctx, 10); err != nil || expired < 1 {
		t.Fatalf("expiry pass = %d, %v", expired, err)
	}
	if n := x3WireCount(t, pool, job.ID, "export.expired"); n != 1 {
		t.Fatalf("export.expired = %d, want 1", n)
	}
	// A second pass finds nothing to expire and announces nothing.
	if _, err := service.RunExpiryPass(ctx, 10); err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, pool, job.ID, "export.expired"); n != 1 {
		t.Fatalf("export.expired after second pass = %d, want 1", n)
	}
}

func TestX3ImportLifecycleEvents(t *testing.T) {
	f := newGenericImportsFixture(t, "X3 Import Co", "RC-X3-IMP")
	job := f.create(t, bulkmodels.TypePrivateOrder, privateOrderCSV, bulkmodels.ModeCommit)
	if n := x3WireCount(t, f.pool, job.ID, "import.requested"); n != 1 {
		t.Fatalf("import.requested = %d, want 1", n)
	}
	f.validate(t, job.ID)
	if n := x3WireCount(t, f.pool, job.ID, "import.validated"); n != 1 {
		t.Fatalf("import.validated = %d, want 1", n)
	}
	f.commit(t, job.ID)
	if n := x3WireCount(t, f.pool, job.ID, "import.committed"); n != 1 {
		t.Fatalf("import.committed = %d, want 1", n)
	}
}

func TestX3InvoicePaymentAndCreditEvents(t *testing.T) {
	pool := testPool(t)
	scope, branch, customer := section2223Scope(t, pool)
	ctx := context.Background()
	svc := w3FinanceService(pool)
	approver := w3Approver(scope)
	issue := func(ref string, amount int64) (string, int64) {
		invoice, err := svc.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN", DueDate: time.Now().UTC().AddDate(0, 0, 10), Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: ref, Description: "Haulage", Quantity: 1, UnitAmountMinor: amount}}})
		if err != nil {
			t.Fatal(err)
		}
		id := invoice["id"].(string)
		if invoice, err = svc.SubmitInvoice(ctx, scope, id, v64(invoice, "version")); err != nil {
			t.Fatal(err)
		}
		if invoice, err = svc.ApproveInvoice(ctx, approver, id, v64(invoice, "version")); err != nil {
			t.Fatal(err)
		}
		if invoice, err = svc.IssueInvoice(ctx, approver, id, v64(invoice, "version")); err != nil {
			t.Fatal(err)
		}
		return id, v64(invoice, "version")
	}
	paid, _ := issue("x3-pay", 10000)
	pay := func(amount, sourceVersion int64) {
		if err := svc.ApplyPayment(ctx, financeopsmodels.PaymentEvent{EventID: ids.New("evt"), OrganizationID: scope.OrganizationID, InvoiceID: paid, PaymentReference: ids.New("pay"), Currency: "NGN", AmountMinor: amount, SourceVersion: sourceVersion}); err != nil {
			t.Fatal(err)
		}
	}
	pay(4000, 1)
	if n := x3WireCount(t, pool, paid, "invoice.partially_paid"); n != 1 {
		t.Fatalf("invoice.partially_paid = %d, want 1", n)
	}
	pay(6000, 2)
	if n := x3WireCount(t, pool, paid, "invoice.paid"); n != 1 {
		t.Fatalf("invoice.paid = %d, want 1", n)
	}

	credited, version := issue("x3-credit", 5000)
	if _, err := svc.CreditInvoice(ctx, approver, credited, financeopsmodels.CreditNoteInput{AmountMinor: 5000, Reason: "cancelled job", ExpectedVersion: version}); err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, pool, credited, "invoice.credited"); n != 1 {
		t.Fatalf("invoice.credited = %d, want 1", n)
	}
}

func TestX3TripProjectionAndGeofenceSpecNames(t *testing.T) {
	f := newSection16Fixture(t)
	ctx := context.Background()
	svc := app.NewSection16(app.Section16Options{Pool: f.pool, Candidates: candidateFactsStub{}, Events: events.NewDomainPublisher(events.NewOutboxRepository(f.pool)), Flags: dispatchmodels.Flags{ControlTower: true, TrackingProjections: true, Geofences: true, Workers: true, TrackingSourceConfigured: true}, Now: func() time.Time { return f.now }})
	geo, err := svc.Dispatch.CreateGeofence(ctx, f.t, dispatchmodels.CreateGeofenceInput{BranchID: f.branch, Name: "X3 depot", GeometryType: "CIRCLE", Geometry: dispatchmodels.Geometry{Center: &dispatchmodels.Point{Latitude: 6.5, Longitude: 3.3}, RadiusMeters: 500}, EventRules: []string{"ENTER", "EXIT"}, IdempotencyKey: "x3-geo"})
	if err != nil {
		t.Fatal(err)
	}
	if geo, err = svc.Dispatch.SetGeofenceActive(ctx, f.t, geo.ID, "ACTIVE", geo.Version); err != nil {
		t.Fatal(err)
	}
	worker := &jobs.Worker{Queue: jobs.NewQueue(f.pool), Metrics: observability.NewMetrics(), Owner: "x3-geofence", PollInterval: 5 * time.Millisecond, LeaseDuration: time.Second, HeartbeatInterval: 100 * time.Millisecond, BatchSize: 10}
	svc.RegisterWorkers(worker)
	workerCtx, cancel := context.WithCancel(ctx)
	done := make(chan struct{})
	go func() { worker.Run(workerCtx); close(done) }()
	defer func() { cancel(); <-done }()

	trip := "trip-x3-" + ids.New("t")
	ingest := func(version int64, lat, lon float64, status string) {
		t.Helper()
		if _, _, err := svc.Tracking.IngestTracking(ctx, trackingmodels.TrackingEvent{EventID: trip + "-" + status + "-" + ids.New("e"), OrganizationID: f.org, SourceService: "driver-dispatch-delivery-service", CanonicalTripReference: trip, OperationalStatus: status, Latitude: &lat, Longitude: &lon, SourceTimestamp: f.now, SourceVersion: version}); err != nil {
			t.Fatal(err)
		}
	}
	ingest(1, 6.5001, 3.3001, "IN_PROGRESS")
	waitForSection16Count(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND section61_event_type='geofence.entered'`, []any{geo.ID}, 1)
	ingest(2, 6.6, 3.4, "IN_PROGRESS")
	waitForSection16Count(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND section61_event_type='geofence.exited'`, []any{geo.ID}, 1)
	ingest(3, 6.6, 3.4, "EN_ROUTE_DROPOFF")
	ingest(4, 6.6, 3.4, "COMPLETED")
	for wire, want := range map[string]int{"trip_projection.created": 1, "trip_projection.location_updated": 1,
		"trip_projection.state_changed": 1, "trip_projection.completed": 1} {
		if n := x3WireCount(t, f.pool, trip, wire); n != want {
			t.Errorf("%s = %d, want %d", wire, n, want)
		}
	}
}

func TestX3WarehouseTaskAndPackingEvents(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "X3 Warehouse Co", "RC-X3-WH-"+ids.New("r"))
	router := section51Router(t, pool)
	owner := seedApprovalMember(t, pool, org.ID, "rol_system_owner", "x3-wh-owner")
	branch := seedBranch(t, pool, org.ID, "X3 WH Branch")
	h := &s51{t: t, router: router, org: org.ID}
	wh := h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouses", map[string]any{"branchId": branch, "code": "WH-X3", "name": "X3 DC", "addressReference": "addr-x3", "timezone": "Africa/Lagos"}, http.StatusCreated)
	warehouseID := wh["id"].(string)
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_warehouses SET status='ACTIVE' WHERE id=$1`, warehouseID); err != nil {
		t.Fatal(err)
	}
	sfx := org.ID[len(org.ID)-6:]
	recv, bin := "loc_x3_recv"+sfx, "loc_x3_bin"+sfx
	for _, l := range [][3]string{{recv, "RECV", "STAGING"}, {bin, "BIN-A", "BIN"}} {
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_storage_locations(id,organization_id,warehouse_id,code,name,location_type)VALUES($1,$2,$3,$4,$4,$5)`, l[0], org.ID, warehouseID, l[1], l[2]); err != nil {
			t.Fatal(err)
		}
	}
	receipt := h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts", map[string]any{
		"warehouseId": warehouseID, "receiptNumber": "GRN-X3-" + sfx, "sourceType": "SUPPLIER", "sourceReference": "PO-X3",
		"receivingLocationId": recv,
		"lines":               []map[string]any{{"sku": "SKU-X3", "ownerType": "ORGANIZATION", "ownerReference": org.ID, "unit": "EACH", "expectedQuantity": 4, "putawayLocationId": bin}},
	}, http.StatusCreated)
	receiptID := receipt["id"].(string)
	line := receipt["lines"].([]any)[0].(map[string]any)["id"].(string)
	receipt = h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+receiptID+"/arrive", map[string]any{"expectedVersion": ver(receipt)}, http.StatusOK)
	receipt = h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+receiptID+"/receive", map[string]any{"expectedVersion": ver(receipt), "lines": []map[string]any{{"lineId": line, "scannedSku": "SKU-X3", "receivedQuantity": 4}}}, http.StatusOK)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/warehouse-receipts/"+receiptID+"/complete", map[string]any{"expectedVersion": ver(receipt)}, http.StatusOK)
	var task string
	if err := pool.QueryRow(ctx, `SELECT id FROM fleet_partner_putaway_tasks WHERE receipt_line_id=$1`, line).Scan(&task); err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, pool, task, "putaway_task.created"); n != 1 {
		t.Fatalf("putaway_task.created = %d, want 1", n)
	}
	h.must(owner, http.MethodPost, "/fleet-partner/v1/putaway-tasks/"+task+"/claim", map[string]any{"clientClaimId": "x3-claim"}, http.StatusOK)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/putaway-tasks/"+task+"/complete", map[string]any{"toLocationId": bin, "scannedLocationCode": "BIN-A", "scannedSku": "SKU-X3", "quantity": 4}, http.StatusOK)

	var item string
	if err := pool.QueryRow(ctx, `SELECT id FROM fleet_partner_inventory_items WHERE location_id=$1 AND sku='SKU-X3'`, bin).Scan(&item); err != nil {
		t.Fatal(err)
	}
	order := h.must(owner, http.MethodPost, "/fleet-partner/v1/fulfilment-orders", map[string]any{"warehouseId": warehouseID, "customerReference": "x3-cust", "lines": []map[string]any{{"inventoryItemId": item, "requestedQuantity": 2}}}, http.StatusCreated)
	orderID := order["id"].(string)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/fulfilment-orders/"+orderID+"/release", map[string]any{"expectedVersion": ver(order)}, http.StatusOK)
	wave := h.must(owner, http.MethodPost, "/fleet-partner/v1/pick-waves", map[string]any{"warehouseId": warehouseID, "waveNumber": "W-X3-" + sfx, "fulfilmentOrderIds": []string{orderID}}, http.StatusCreated)
	waveID := wave["id"].(string)
	pick := wave["tasks"].([]any)[0].(map[string]any)["id"].(string)
	if n := x3WireCount(t, pool, waveID, "pick_wave.created"); n != 1 {
		t.Fatalf("pick_wave.created = %d, want 1", n)
	}
	if n := x3WireCount(t, pool, pick, "pick_task.created"); n != 1 {
		t.Fatalf("pick_task.created = %d, want 1", n)
	}
	h.must(owner, http.MethodPost, "/fleet-partner/v1/pick-tasks/"+pick+"/claim", map[string]any{"clientClaimId": "x3-pick"}, http.StatusOK)
	h.must(owner, http.MethodPost, "/fleet-partner/v1/pick-tasks/"+pick+"/complete", map[string]any{"scannedLocationCode": "BIN-A", "scannedSku": "SKU-X3", "pickedQuantity": 2}, http.StatusOK)
	if n := x3WireCount(t, pool, pick, "pick_task.completed"); n != 1 {
		t.Fatalf("pick_task.completed = %d, want 1", n)
	}
	unit := h.must(owner, http.MethodPost, "/fleet-partner/v1/packing-units", map[string]any{"fulfilmentOrderId": orderID, "packingCode": "PK-X3-" + sfx, "sealNumber": "SEAL-X3", "contents": []map[string]any{{"inventoryItemId": item, "quantity": 2}}}, http.StatusCreated)
	if n := x3WireCount(t, pool, unit["id"].(string), "packing_unit.sealed"); n != 1 {
		t.Fatalf("packing_unit.sealed = %d, want 1", n)
	}
}

func TestX3InspectionStartedAndProviderAssetChanged(t *testing.T) {
	f := newAssetLifecycleFixture(t)
	ctx := context.Background()
	asset := f.asset(t, "X3-AST")
	assignment, err := f.svc.Assign(ctx, f.t, asset.ID, assetsmodels.Assignment{ProviderMembershipID: f.member, AssignmentType: "PRIMARY", StartAt: f.now.Add(-time.Hour)})
	if err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, f.pool, f.member, "provider_asset.changed"); n != 1 {
		t.Fatalf("provider_asset.changed after assign = %d, want 1", n)
	}
	var status any
	if err := f.pool.QueryRow(ctx, `SELECT payload->'payload'->'status' FROM fleet_partner_outbox WHERE aggregate_id=$1 AND section61_event_type='provider_asset.changed'`, f.member).Scan(&status); err != nil || status != nil {
		t.Fatalf("provider_asset.changed must not carry a status eligibility receivers would read: %v %v", status, err)
	}
	asset, _ = f.svc.GetAsset(ctx, f.t, asset.ID)
	if _, err := f.svc.UnassignProvider(ctx, f.t, asset.ID, assetsmodels.UnassignInput{AssignmentID: assignment.ID, Reason: "shift ended", ExpectedVersion: asset.Version}); err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, f.pool, f.member, "provider_asset.changed"); n != 2 {
		t.Fatalf("provider_asset.changed after unassign = %d, want 2", n)
	}

	tpl, err := f.svc.SaveTemplate(ctx, f.t, "", 0, inspectionsmodels.Template{Name: "X3 Daily", ChecklistItems: json.RawMessage(`[{"code":"brakes","required":true}]`), CriticalityRules: json.RawMessage(`{}`)})
	if err != nil {
		t.Fatal(err)
	}
	ins, err := f.svc.CreateInspection(ctx, f.t, inspectionsmodels.Inspection{AssetID: asset.ID, TemplateID: tpl.ID, InspectorMembershipID: f.member})
	if err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, f.pool, ins.ID, "inspection.started"); n != 1 {
		t.Fatalf("inspection.started = %d, want 1", n)
	}
}

func TestX3CRMSpecNames(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "X3 CRM Co", "RC-X3-CRM")
	repo := crmrepos.NewRepository(pool)
	service := crmusecases.NewService(crmusecases.Options{Pool: pool, Repository: repo, Metrics: observability.NewMetrics(), Flags: allCRMFlagsOn(),
		Events:      events.NewDomainPublisher(events.NewOutboxRepository(pool)),
		TokenSecret: []byte("crm-token-secret-for-integration-tests"), ContactSecret: []byte("crm-contact-secret-for-integration-tests"), TokenTTL: time.Hour})
	scope := tenant.Context{OrganizationID: org.ID, OrganizationUserID: "usr_x3_crm", ActorType: tenant.ActorTypeOrganizationUser, ActorID: "usr_x3_crm"}
	f := &crmFixture{pool: pool, service: service, repo: repo, tenant: scope}
	customer := f.activeCustomer(t, "X3 Credit Ltd")

	profile, err := service.SetCreditProfile(ctx, scope, customer.ID, crmusecases.SetCreditProfileInput{Currency: "NGN", PaymentTermsDays: 30, IdempotencyKey: "x3-credit", ReasonCode: "initial"})
	if err != nil {
		t.Fatal(err)
	}
	held, err := service.ApplyCreditHold(ctx, scope, customer.ID, crmusecases.CreditHoldInput{HoldStatus: crmmodels.HoldOnHold, ReasonCode: "overdue_balance", ExpectedVersion: profile.Version, IdempotencyKey: "x3-hold"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := service.ReleaseCreditHold(ctx, scope, customer.ID, crmusecases.CreditHoldInput{ReasonCode: "payment_received", ExpectedVersion: held.Version, IdempotencyKey: "x3-release"}); err != nil {
		t.Fatal(err)
	}
	x3RequireWire(t, pool, org.ID, "customer.credit_hold_created", "customer.credit_hold_lifted")

	sla, err := service.CreateSLA(ctx, scope, crmusecases.CreateSLAInput{CustomerID: customer.ID, MetricCode: crmmodels.MetricDeliveryOnTime,
		TargetValue: "95", MeasurementUnit: "PERCENT", MeasurementWindow: "MONTHLY", EffectiveFrom: time.Now().UTC().Add(-time.Hour), IdempotencyKey: "x3-sla"})
	if err != nil {
		t.Fatal(err)
	}
	target := "97"
	if _, err := service.UpdateSLA(ctx, scope, sla.ID, crmusecases.UpdateSLAInput{TargetValue: &target, ExpectedVersion: sla.Version}); err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, pool, sla.ID, "sla.updated"); n != 1 {
		t.Fatalf("sla.updated = %d, want 1", n)
	}
	if n := x3WireCount(t, pool, sla.ID, "sla.created"); n != 1 {
		t.Fatalf("an SLA edit must not announce sla.created again; sla.created = %d", n)
	}

	lead, err := service.CreateLead(ctx, scope, crmusecases.CreateLeadInput{CompanyName: "X3 Prospect Ltd", IdempotencyKey: "x3-lead-1"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := service.ChangeLeadStatus(ctx, scope, lead.ID, crmusecases.ChangeLeadStatusInput{Status: "QUALIFIED", ExpectedVersion: lead.Version, IdempotencyKey: "x3-q"}); err != nil {
		t.Fatal(err)
	}
	lost, err := service.CreateLead(ctx, scope, crmusecases.CreateLeadInput{CompanyName: "X3 Not A Fit Ltd", IdempotencyKey: "x3-lead-2"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := service.ChangeLeadStatus(ctx, scope, lost.ID, crmusecases.ChangeLeadStatusInput{Status: "DISQUALIFIED", ReasonCode: "NO_BUDGET", ExpectedVersion: lost.Version, IdempotencyKey: "x3-dq"}); err != nil {
		t.Fatal(err)
	}
	if n := x3WireCount(t, pool, lead.ID, "lead.qualified"); n != 1 {
		t.Fatalf("lead.qualified = %d, want 1", n)
	}
	if n := x3WireCount(t, pool, lost.ID, "lead.lost"); n != 1 {
		t.Fatalf("lead.lost = %d, want 1", n)
	}
}
