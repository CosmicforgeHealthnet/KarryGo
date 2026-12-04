package integration_test

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	crmrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/repositories"
	ordersmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/models"
	ordersrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/repositories"
	ordersusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/usecases"
	packagesrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/repositories"
	packagesusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/usecases"
	privatemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/models"
	privateusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/usecases"
	catalogrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/servicecatalog/repositories"
	shipmentsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// section66NestedOrders builds an orders service that can create an order
// with its stops, shipments, cargo and packages in one command. writable
// controls whether the packages service accepts writes, so a test can make
// the last part of a nested creation fail after the first parts were
// written in the same transaction.
func section66NestedOrders(f *shipmentsFixture, packagesWritable bool) *ordersusecases.Service {
	packages := packagesusecases.NewService(packagesusecases.Options{Pool: f.pool, Repository: packagesrepos.NewRepository(f.pool),
		Shipments: app.NewPackagesShipmentsAdapter(shipmentsrepos.NewRepository(f.pool)),
		Flags:     packagesusecases.Flags{Enabled: true, WritesEnabled: packagesWritable}})
	return ordersusecases.NewService(ordersusecases.Options{
		Pool: f.pool, Repository: ordersrepos.NewRepository(f.pool),
		Catalog: app.NewOrdersCatalogAdapter(catalogrepos.NewRepository(f.pool)),
		CRM:     app.NewOrdersCRMAdapter(crmrepos.NewRepository(f.pool)),
		Metrics: observability.NewMetrics(), Flags: allOrdersFlagsOn(),
	}).WithNestedShipments(app.NewOrdersNestedShipmentsAdapter(f.shipments, packages))
}

func section66NestedInput(customerID, itemID string) ordersusecases.CreateInput {
	start := time.Now().UTC().Add(2 * time.Hour)
	end := start.Add(4 * time.Hour)
	return ordersusecases.CreateInput{
		CustomerID: customerID, ServiceCatalogItemID: itemID, Timezone: "Africa/Lagos",
		Stops: []ordersusecases.AddStopInput{
			{StopType: ordersmodels.StopTypePickup, Timezone: "Africa/Lagos", TimeWindowStart: &start, TimeWindowEnd: &end},
			{StopType: ordersmodels.StopTypeDelivery, Timezone: "Africa/Lagos", TimeWindowStart: &start, TimeWindowEnd: &end},
		},
		Shipments: []ordersusecases.NestedShipmentInput{{
			OriginStopIndex: 0, DestinationStopIndex: 1, DeclaredValueCurrency: "NGN",
			CargoItems: []ordersusecases.NestedCargoItemInput{{Description: "Pallets", Quantity: "4", Unit: "PALLET", DeclaredValueCurrency: "NGN"}},
			Packages: []ordersusecases.NestedPackageInput{
				{PackageType: "BOX", Length: "10", Width: "10", Height: "10", DimensionUnit: "CM", Weight: "2", WeightUnit: "KG", DeclaredValueCurrency: "NGN"},
				{PackageType: "BOX", Length: "20", Width: "20", Height: "20", DimensionUnit: "CM", Weight: "4", WeightUnit: "KG", DeclaredValueCurrency: "NGN"},
			},
		}},
	}
}

// section66OrgCounts counts every row a nested order creation writes for
// the organization.
func section66OrgCounts(t *testing.T, f *shipmentsFixture) map[string]int {
	t.Helper()
	org := f.tenant.OrganizationID
	return map[string]int{
		"orders":    countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_private_orders WHERE organization_id=$1`, org),
		"stops":     countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_order_stops WHERE organization_id=$1`, org),
		"history":   countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_private_order_history WHERE organization_id=$1`, org),
		"shipments": countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_shipments WHERE organization_id=$1`, org),
		"cargo":     countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_cargo_items WHERE organization_id=$1`, org),
		"packages":  countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_packages WHERE organization_id=$1`, org),
		"outbox":    countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE organization_id=$1`, org),
	}
}

// TestSection66_ORD001_NestedOrderCommitsAllOrNothing: an order created with
// its stops, shipment, cargo and packages commits every resource and its
// history together; when the last part (the packages) fails after the order,
// stops, shipment and cargo were already written in the same transaction,
// nothing at all remains.
func TestSection66_ORD001_NestedOrderCommitsAllOrNothing(t *testing.T) {
	f := newShipmentsFixture(t)
	ctx := context.Background()
	customer := f.customer(t, "S66 Nested Co")
	item := f.activeCatalogItem(t, "S66_NESTED")

	before := section66OrgCounts(t, f)
	failing := section66NestedOrders(f, false)
	if _, err := failing.Create(ctx, f.tenant, section66NestedInput(customer.ID, item.ID)); err == nil {
		t.Fatal("nested creation with failing package writes must fail")
	}
	if after := section66OrgCounts(t, f); after["orders"] != before["orders"] || after["stops"] != before["stops"] ||
		after["history"] != before["history"] || after["shipments"] != before["shipments"] ||
		after["cargo"] != before["cargo"] || after["packages"] != before["packages"] || after["outbox"] != before["outbox"] {
		t.Fatalf("a failed nested creation left rows behind: before=%v after=%v", before, after)
	}

	order, err := section66NestedOrders(f, true).Create(ctx, f.tenant, section66NestedInput(customer.ID, item.ID))
	if err != nil {
		t.Fatalf("nested create: %v", err)
	}
	if order.Status != ordersmodels.StatusDraft {
		t.Fatalf("order status = %s", order.Status)
	}
	stops, err := f.orders.ListStops(ctx, f.tenant, order.ID)
	if err != nil || len(stops) != 2 || stops[0].Sequence != 0 || stops[1].Sequence != 1 {
		t.Fatalf("stops = %+v err=%v", stops, err)
	}
	var shipmentID, origin, destination string
	var packageCount int
	if err = f.pool.QueryRow(ctx, `SELECT id,origin_stop_id,destination_stop_id,package_count FROM fleet_partner_shipments WHERE organization_id=$1 AND order_id=$2`,
		f.tenant.OrganizationID, order.ID).Scan(&shipmentID, &origin, &destination, &packageCount); err != nil {
		t.Fatal(err)
	}
	if origin != stops[0].ID || destination != stops[1].ID || packageCount != 2 {
		t.Fatalf("shipment origin=%s destination=%s packages=%d", origin, destination, packageCount)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_cargo_items WHERE shipment_id=$1`, shipmentID); n != 1 {
		t.Fatalf("cargo items = %d", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_packages WHERE shipment_id=$1`, shipmentID); n != 2 {
		t.Fatalf("packages = %d", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_package_history h JOIN fleet_partner_packages p ON p.id=h.package_id WHERE p.shipment_id=$1 AND h.new_status='CREATED'`, shipmentID); n != 2 {
		t.Fatalf("package history = %d", n)
	}
	history, err := f.orders.History(ctx, f.tenant, order.ID)
	if err != nil || len(history) != 1 || history[0].NewStatus != ordersmodels.StatusDraft {
		t.Fatalf("order history = %+v err=%v", history, err)
	}
}

// TestSection66_ORD002_InvalidStopsAndCargoReturnFieldErrorsWithoutWrites: a
// shipment whose delivery comes before its pickup, a stop of an unknown
// type and restricted cargo whose hazardous classification is not declared
// are all reported at once as 422 field errors, and nothing is written.
func TestSection66_ORD002_InvalidStopsAndCargoReturnFieldErrorsWithoutWrites(t *testing.T) {
	f := newShipmentsFixture(t)
	ctx := context.Background()
	customer := f.customer(t, "S66 Invalid Co")
	item := f.activeCatalogItem(t, "S66_INVALID")
	in := section66NestedInput(customer.ID, item.ID)
	in.Stops = append(in.Stops, ordersusecases.AddStopInput{StopType: "TELEPORT", Timezone: "Africa/Lagos"})
	in.Shipments[0].OriginStopIndex, in.Shipments[0].DestinationStopIndex = 1, 0
	in.Shipments[0].CargoItems = append(in.Shipments[0].CargoItems,
		ordersusecases.NestedCargoItemInput{Description: "Solvent drums", Quantity: "2", Unit: "DRUM", HandlingCategory: "DANGEROUS_GOODS", DeclaredValueCurrency: "NGN"})

	before := section66OrgCounts(t, f)
	_, err := section66NestedOrders(f, true).Create(ctx, f.tenant, in)
	appErr := apperrors.From(err)
	if err == nil || appErr.Status != 422 {
		t.Fatalf("invalid nested order = %v, want 422", err)
	}
	fields := map[string]string{}
	for _, v := range appErr.Fields {
		fields[v.Field] = v.Message
	}
	for field, message := range map[string]string{
		"stops[2].stopType":                                  "unsupported",
		"shipments[0].destinationStopIndex":                  "sequence_invalid",
		"shipments[0].cargoItems[1].hazardousClassification": "required_for_restricted_cargo",
	} {
		if fields[field] != message {
			t.Fatalf("field %s = %q, want %q (all fields %v)", field, fields[field], message, fields)
		}
	}
	if after := section66OrgCounts(t, f); after["orders"] != before["orders"] || after["stops"] != before["stops"] ||
		after["shipments"] != before["shipments"] || after["cargo"] != before["cargo"] || after["outbox"] != before["outbox"] {
		t.Fatalf("an invalid nested order wrote rows: before=%v after=%v", before, after)
	}

	// Declared restricted cargo in the right sequence is accepted.
	valid := section66NestedInput(customer.ID, item.ID)
	valid.Shipments[0].CargoItems = append(valid.Shipments[0].CargoItems,
		ordersusecases.NestedCargoItemInput{Description: "Solvent drums", Quantity: "2", Unit: "DRUM", HandlingCategory: "DANGEROUS_GOODS",
			HazardousClassification: "UN1993 Class 3", DeclaredValueCurrency: "NGN"})
	if _, err = section66NestedOrders(f, true).Create(ctx, f.tenant, valid); err != nil {
		t.Fatalf("declared restricted cargo: %v", err)
	}
}

// section66CancelPort records which execution-source command the worker
// sends for an operation.
type section66CancelPort struct{ submits, cancels int }

func (p *section66CancelPort) Submit(context.Context, tenant.Context, privatemodels.ExecutionOperation) (privateusecases.ExecutionOutcome, error) {
	p.submits++
	return privateusecases.ExecutionOutcome{Definite: true, Confirmed: true, CanonicalRequestReference: "req_s66", CanonicalTripReference: "trip_s66", NormalizedStatus: "CONFIRMED", SourceVersion: 1}, nil
}
func (p *section66CancelPort) ReadBack(context.Context, tenant.Context, privatemodels.ExecutionOperation) (privateusecases.ExecutionOutcome, error) {
	return privateusecases.ExecutionOutcome{}, nil
}
func (p *section66CancelPort) Cancel(context.Context, tenant.Context, privatemodels.ExecutionOperation, string) (privateusecases.ExecutionOutcome, error) {
	p.cancels++
	return privateusecases.ExecutionOutcome{Definite: true, Confirmed: true, NormalizedStatus: "CANCELLED", SourceVersion: 2}, nil
}
func (p *section66CancelPort) ReadCancellation(context.Context, tenant.Context, privatemodels.ExecutionOperation) (privateusecases.ExecutionOutcome, error) {
	return privateusecases.ExecutionOutcome{}, nil
}

// TestSection66_ORD004_DraftCancelsLocallyExecutionCancelsAtSource: a draft
// order is cancelled locally (status, history, no execution command); an
// order whose execution was requested cannot be cancelled by a local status
// write -- its work is stopped through the execution source, which receives
// exactly one cancel command.
func TestSection66_ORD004_DraftCancelsLocallyExecutionCancelsAtSource(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()

	customer := f.customer(t, "S66 Cancel Draft")
	item := f.activeCatalogItem(t, "S66_CANCEL_DRAFT")
	draft := draftBranchOrderWithStops(t, f.orders, f.tenant, f.branchID, customer.ID, item.ID)
	cancelled, err := f.orders.Cancel(ctx, f.tenant, draft.ID, draft.Version, "CUSTOMER_REQUEST")
	if err != nil || cancelled.Status != ordersmodels.StatusCancelled {
		t.Fatalf("draft cancel = %+v err=%v", cancelled, err)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_private_order_history WHERE order_id=$1 AND new_status='CANCELLED'`, draft.ID); n != 1 {
		t.Fatalf("draft cancel history = %d", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_private_execution_operations WHERE private_order_id=$1`, draft.ID); n != 0 {
		t.Fatalf("a draft cancellation created %d execution operations", n)
	}

	order := f.confirmedOrder(t, "S66CancelExec")
	shipment := f.readyShipment(t, order)
	assignment := f.assign(t, shipment.ID, "prov_s66_cancel")
	f.accept(t, assignment)
	assigned, err := f.orders.Get(ctx, f.tenant, order.ID)
	if err != nil {
		t.Fatal(err)
	}
	requested, err := f.orders.RequestExecution(ctx, f.tenant, order.ID, assigned.Version)
	if err != nil || requested.Order.Status != ordersmodels.StatusExecutionRequested {
		t.Fatalf("request execution = %+v err=%v", requested, err)
	}
	if _, err = f.orders.Cancel(ctx, f.tenant, order.ID, requested.Order.Version, "CUSTOMER_REQUEST"); codeString(err) != "order_not_cancellable" {
		t.Fatalf("local cancel of an executing order = %v", err)
	}
	if s := f.orderStatus(t, order.ID); s != ordersmodels.StatusExecutionRequested {
		t.Fatalf("refused cancel changed the order to %s", s)
	}
	current, err := f.repo.GetAssignment(ctx, nil, f.tenant.OrganizationID, assignment.ID)
	if err != nil {
		t.Fatal(err)
	}
	withdrawn, err := f.private.Cancel(ctx, f.tenant, assignment.ID, current.Version)
	if err != nil || withdrawn.Status != privatemodels.StatusCancelled {
		t.Fatalf("assignment cancel = %+v err=%v", withdrawn, err)
	}
	var opStatus string
	if err = f.pool.QueryRow(ctx, `SELECT status FROM fleet_partner_private_execution_operations WHERE assignment_id=$1`, assignment.ID).Scan(&opStatus); err != nil || opStatus != "CANCELLATION_PENDING" {
		t.Fatalf("execution operation = %s err=%v", opStatus, err)
	}
	port := &section66CancelPort{}
	if _, err = f.private.RunExecutionPass(ctx, port, privateusecases.ExecutionWorkerConfig{Owner: "s66-cancel",
		Lease: 3 * time.Second, BatchSize: 10, MaxAttempts: 3}); err != nil {
		t.Fatal(err)
	}
	if port.cancels != 1 || port.submits != 0 {
		t.Fatalf("source commands: cancels=%d submits=%d, want one cancel and no submit", port.cancels, port.submits)
	}
}
