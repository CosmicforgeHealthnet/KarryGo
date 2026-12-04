package integration_test

import (
	"context"
	"fmt"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	marketusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	ordersmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/models"
	ordersrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/repositories"
	privateusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/usecases"
	shipmentsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/models"
	shipmentsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// s58ExecutingShipment drives a shipment to an executing trip and returns
// the shipment, order, operation id and an ingestion service.
func s58ExecutingShipment(t *testing.T, f *privateLifecycleFixture, name string) (shipmentsmodels.Shipment, ordersmodels.Order, string, *marketusecases.Service) {
	t.Helper()
	ctx := context.Background()
	order := f.confirmedOrder(t, name)
	shipment := f.readyShipment(t, order)
	assignment := f.assign(t, shipment.ID, "prov_"+name)
	f.accept(t, assignment)
	op, err := f.repo.GetExecutionByAssignment(ctx, nil, f.tenant.OrganizationID, assignment.ID)
	if err != nil {
		t.Fatal(err)
	}
	port := &executionPortStub{result: privateusecases.ExecutionOutcome{Definite: true, Confirmed: true,
		CanonicalRequestReference: "req_" + name, CanonicalTripReference: "trip_" + name, NormalizedStatus: "CONFIRMED", SourceVersion: 1}}
	if _, err = f.private.RunExecutionPass(ctx, port, privateusecases.ExecutionWorkerConfig{Owner: name,
		Lease: 3 * time.Second, BatchSize: 10, MaxAttempts: 3}); err != nil {
		t.Fatal(err)
	}
	return shipment, order, op.ID, marketusecases.NewService(marketusecases.Options{Pool: f.pool, PrivateEvents: f.projector})
}

// TestSection58_ShipmentDeliveryMilestones covers 58.6: in transit, at hub,
// out for delivery and delivered from authoritative execution events, with
// the order completing from a DELIVERED shipment; and a delivery failure,
// return and returned path.
func TestSection58_ShipmentDeliveryMilestones(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()
	shipment, order, opID, ingestion := s58ExecutingShipment(t, f, "s58ship")
	for i, status := range []string{"IN_TRANSIT", "AT_HUB", "IN_TRANSIT", "OUT_FOR_DELIVERY", "DELIVERED"} {
		eventType := marketusecases.EventTripStatusChanged
		if status == "DELIVERED" {
			eventType = marketusecases.EventTripCompleted
		}
		if _, err := ingestion.IngestEvent(ctx, nil, privateLifecycleEvent(opID, "trip_s58ship", fmt.Sprintf("evt_s58ship_%d", i),
			eventType, status, int64(i+1))); err != nil {
			t.Fatal(err)
		}
		want := status
		if got := f.shipmentStatus(t, shipment.ID); got != want {
			t.Fatalf("after %s shipment = %s", status, got)
		}
	}
	if s := f.orderStatus(t, order.ID); s != ordersmodels.StatusCompleted {
		t.Fatalf("order after delivery = %s, want COMPLETED", s)
	}

	failed, _, failedOp, ingestion2 := s58ExecutingShipment(t, f, "s58ret")
	for i, status := range []string{"IN_TRANSIT", "OUT_FOR_DELIVERY", "DELIVERY_FAILED", "RETURNING", "RETURNED"} {
		if _, err := ingestion2.IngestEvent(ctx, nil, privateLifecycleEvent(failedOp, "trip_s58ret", fmt.Sprintf("evt_s58ret_%d", i),
			marketusecases.EventTripStatusChanged, status, int64(i+1))); err != nil {
			t.Fatal(err)
		}
		if got := f.shipmentStatus(t, failed.ID); got != status {
			t.Fatalf("after %s shipment = %s", status, got)
		}
	}
}

// TestSection58_DeliveredRequiresRequiredProof: a published BLOCK proof
// policy without captured proof holds the shipment in EXCEPTION instead of
// DELIVERED.
func TestSection58_DeliveredRequiresRequiredProof(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()
	if _, err := f.pool.Exec(ctx, `INSERT INTO fleet_partner_proof_policies(id,organization_id,policy_scope,required_proof_types,minimum_count,failure_policy,status,created_by)VALUES($1,$2,'ORGANIZATION','["PHOTO"]',1,'BLOCK','PUBLISHED','test')`, ids.New("ppl"), f.tenant.OrganizationID); err != nil {
		t.Fatal(err)
	}
	shipment, _, opID, ingestion := s58ExecutingShipment(t, f, "s58proof")
	for i, status := range []string{"IN_TRANSIT", "OUT_FOR_DELIVERY", "DELIVERED"} {
		if _, err := ingestion.IngestEvent(ctx, nil, privateLifecycleEvent(opID, "trip_s58proof", fmt.Sprintf("evt_s58proof_%d", i),
			marketusecases.EventTripStatusChanged, status, int64(i+1))); err != nil {
			t.Fatal(err)
		}
	}
	if got := f.shipmentStatus(t, shipment.ID); got != shipmentsmodels.ShipmentException {
		t.Fatalf("delivered without required proof = %s, want EXCEPTION", got)
	}
}

// TestSection58_ManifestCloseMarksShipmentManifested exercises the manifests
// -> shipments port and the repository guard on shipment status writes.
func TestSection58_ManifestCloseMarksShipmentManifested(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()
	order := f.confirmedOrder(t, "s58manifest")
	shipment := f.readyShipment(t, order)
	shipments := shipmentsrepos.NewRepository(f.pool)
	adapter := app.NewShipmentManifestAdapter(ordersrepos.NewRepository(f.pool), shipments, events.NewDomainPublisher(events.NewOutboxRepository(f.pool)))
	if err := database.WithinTx(ctx, f.pool, func(tx pgx.Tx) error {
		return adapter.MarkManifested(ctx, tx, f.tenant.OrganizationID, shipment.ID, "mfs_test", "ORGANIZATION_USER", "user", "corr")
	}); err != nil {
		t.Fatal(err)
	}
	if got := f.shipmentStatus(t, shipment.ID); got != shipmentsmodels.ShipmentManifested {
		t.Fatalf("after manifest close = %s", got)
	}
	current, _ := shipments.Get(ctx, nil, f.tenant.OrganizationID, shipment.ID)
	if _, err := shipments.SetStatus(ctx, nil, f.tenant.OrganizationID, shipment.ID, current.Version, shipmentsmodels.ShipmentDelivered, "test"); err == nil {
		t.Fatal("MANIFESTED -> DELIVERED must be refused by the repository guard")
	}
}
