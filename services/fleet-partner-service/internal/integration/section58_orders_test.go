package integration_test

import (
	"context"
	"testing"
	"time"

	marketusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	ordersmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/models"
	privatemodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/models"
	privateusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/privateoperations/usecases"
)

// TestSection58_OrderRequestExecution covers 58.5 POST
// /orders/{id}/request-execution: refused before a provider accepted,
// ASSIGNED -> EXECUTION_REQUESTED with the single execution request
// reported (never a second one), an idempotent replay, and trip events
// carrying the order on to IN_PROGRESS and COMPLETED.
func TestSection58_OrderRequestExecution(t *testing.T) {
	f := newPrivateLifecycleFixture(t)
	ctx := context.Background()
	order := f.confirmedOrder(t, "S58ExecCo")
	if _, err := f.orders.RequestExecution(ctx, f.tenant, order.ID, order.Version); err == nil {
		t.Fatal("request-execution on a CONFIRMED order must be refused")
	}
	shipment := f.readyShipment(t, order)
	assignment := f.assign(t, shipment.ID, "prov_s58_exec")
	f.accept(t, assignment)
	assigned, err := f.orders.Get(ctx, f.tenant, order.ID)
	if err != nil || assigned.Status != ordersmodels.StatusAssigned {
		t.Fatalf("setup order = %+v %v", assigned, err)
	}
	if _, err := f.orders.RequestExecution(ctx, f.tenant, order.ID, assigned.Version+5); err == nil {
		t.Fatal("a stale version must be refused")
	}
	result, err := f.orders.RequestExecution(ctx, f.tenant, order.ID, assigned.Version)
	if err != nil || result.Order.Status != ordersmodels.StatusExecutionRequested || len(result.Executions) != 1 ||
		result.Executions[0].Status != privatemodels.ExecutionPending {
		t.Fatalf("request execution = %+v %v", result, err)
	}
	if ordersmodels.SpecStatus(ordersmodels.StatusInProgress) != "IN_EXECUTION" || ordersmodels.SpecStatus(ordersmodels.StatusAwaitingApproval) != "SUBMITTED" {
		t.Fatal("spec status mapping")
	}
	replay, err := f.orders.RequestExecution(ctx, f.tenant, order.ID, assigned.Version)
	if err != nil || replay.Order.Version != result.Order.Version {
		t.Fatalf("replay = %+v %v", replay, err)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='organization.orders.order.execution_requested.v1'`, order.ID); n != 1 {
		t.Fatalf("execution_requested events = %d, want 1", n)
	}
	if n := countWhere(t, f.pool, `SELECT count(*) FROM fleet_partner_private_execution_operations WHERE private_order_id=$1`, order.ID); n != 1 {
		t.Fatalf("execution operations = %d; request-execution must never create a second", n)
	}

	op, err := f.repo.GetExecutionByAssignment(ctx, nil, f.tenant.OrganizationID, assignment.ID)
	if err != nil {
		t.Fatal(err)
	}
	port := &executionPortStub{result: privateusecases.ExecutionOutcome{Definite: true, Confirmed: true,
		CanonicalRequestReference: "req_s58", CanonicalTripReference: "trip_s58", NormalizedStatus: "CONFIRMED", SourceVersion: 1}}
	if _, err = f.private.RunExecutionPass(ctx, port, privateusecases.ExecutionWorkerConfig{Owner: "s58",
		Lease: 3 * time.Second, BatchSize: 10, MaxAttempts: 3}); err != nil || port.calls != 1 {
		t.Fatalf("execution pass err=%v calls=%d", err, port.calls)
	}
	ingestion := marketusecases.NewService(marketusecases.Options{Pool: f.pool, PrivateEvents: f.projector})
	if _, err = ingestion.IngestEvent(ctx, nil, privateLifecycleEvent(op.ID, "trip_s58", "evt_s58_1",
		marketusecases.EventTripStatusChanged, "IN_TRANSIT", 1)); err != nil {
		t.Fatal(err)
	}
	if s := f.orderStatus(t, order.ID); s != ordersmodels.StatusInProgress {
		t.Fatalf("after trip start = %s, want IN_PROGRESS", s)
	}
	if _, err = ingestion.IngestEvent(ctx, nil, privateLifecycleEvent(op.ID, "trip_s58", "evt_s58_2",
		marketusecases.EventTripCompleted, "COMPLETED", 2)); err != nil {
		t.Fatal(err)
	}
	if s := f.orderStatus(t, order.ID); s != ordersmodels.StatusCompleted {
		t.Fatalf("after trip completion = %s", s)
	}
}
