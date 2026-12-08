package orders

import (
	"context"
	"encoding/json"
	"errors"
	"github.com/google/uuid"
	"strings"
	"testing"
	"time"
)

func TestDispatchEnvelopeAcceptsSourceCorrelation(t *testing.T) {
	var event DispatchCommerceEvent
	d := json.NewDecoder(strings.NewReader(`{"eventId":"event","correlationId":"operation","causationId":"command"}`))
	d.DisallowUnknownFields()
	if err := d.Decode(&event); err != nil {
		t.Fatal(err)
	}
	if event.CorrelationID != "operation" || event.CausationID != "command" {
		t.Fatal("source trace lost")
	}
}
func TestOutOfOrderDeliveryRemainsRetryable(t *testing.T) {
	for _, kind := range []string{"PICKED_UP", "DELIVERING", "DELIVERED"} {
		err := dispatchProgressError(kind, ErrOrderConflict)
		if !errors.Is(err, errDispatchProgressPending) || errors.Is(err, ErrOrderConflict) {
			t.Fatalf("%s permanently rejected: %v", kind, err)
		}
	}
	if dispatchProgressError("PROVIDER_ASSIGNED", ErrOrderConflict) != ErrOrderConflict {
		t.Fatal("unrelated invalid event became retryable")
	}
	if dispatchProgressError("DELIVERED", ErrForbidden) != ErrForbidden {
		t.Fatal("scope failure became retryable")
	}
}

func TestDispatchDeliveryBeforePickupRetriesPostgres(t *testing.T) {
	pool := confidenceETATestPool(t)
	ctx := context.Background()
	ref, parcel := seedAdministrativeDispatchReference(t, pool)
	var parent, child, slot, operation string
	if err := pool.QueryRow(ctx, `SELECT g.parent_order_id,p.vendor_order_id,pm.slot_ref,r.mission_ref FROM commerce_platform_mission_refs r JOIN commerce_fulfilment_groups g ON g.id=r.group_id JOIN commerce_fulfilment_plan_missions pm ON pm.id=r.plan_mission_id JOIN commerce_fulfilment_plan_mission_parcels mp ON mp.plan_mission_id=pm.id JOIN commerce_fulfilment_parcels p ON p.id=mp.parcel_id WHERE r.id=$1`, ref).Scan(&parent, &child, &slot, &operation); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `UPDATE commerce_vendor_orders SET status='READY_FOR_PICKUP',logistics_mission_ref=$2,effective_logistics_mission_ref=$2,effective_delivery_responsibility='PLATFORM_LOGISTICS' WHERE id=$1`, child, slot); err != nil {
		t.Fatal(err)
	}
	svc := &Service{store: NewStore(pool), enabled: true, now: time.Now}
	mission := "dcm_" + uuid.NewString()
	event := func(id, state string, version int64) DispatchCommerceEvent {
		raw, _ := json.Marshal(map[string]any{"missionRef": mission, "operationRef": operation, "missionSlotRef": slot, "state": state, "parcelRefs": []string{parcel}, "sourceVersion": version})
		return DispatchCommerceEvent{EventID: id, EventType: "commerce.mission.changed.v1", SchemaVersion: 1, SourceService: DispatchServiceCaller, AggregateType: "COMMERCE_MISSION", AggregateID: mission, AggregateVersion: version, OccurredAt: time.Now(), Payload: raw, PayloadHash: hashDispatchPayload(raw)}
	}
	complete := event(uuid.NewString(), "COMPLETED", 8)
	if err := svc.ApplyDispatchCommerceEvent(ctx, complete); !errors.Is(err, errDispatchProgressPending) {
		t.Fatalf("early completion not retryable: %v", err)
	}
	pickup := event(uuid.NewString(), "PICKED_UP", 7)
	pickup.EventType = "commerce.stop.changed.v1"
	var payload map[string]any
	_ = json.Unmarshal(pickup.Payload, &payload)
	payload["status"] = "PICKED_UP"
	pickup.Payload, _ = json.Marshal(payload)
	pickup.PayloadHash = hashDispatchPayload(pickup.Payload)
	if err := svc.ApplyDispatchCommerceEvent(ctx, pickup); err != nil {
		t.Fatal(err)
	}
	if err := svc.ApplyDispatchCommerceEvent(ctx, complete); err != nil {
		t.Fatal(err)
	}
	var status string
	if err := pool.QueryRow(ctx, `SELECT status FROM commerce_vendor_orders WHERE id=$1`, child).Scan(&status); err != nil || status != "DELIVERED" {
		t.Fatalf("order stranded: %s %v", status, err)
	}
}
