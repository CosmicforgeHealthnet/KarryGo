package orders

import (
	"context"
	"encoding/json"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

func deliveryFactAt(eventType string, at time.Time, payload map[string]any) deliveryFact {
	raw, _ := json.Marshal(payload)
	if payload == nil {
		raw = []byte(`{}`)
	}
	return deliveryFact{EventType: eventType, OccurredAt: at, Payload: raw}
}

func platformOrder(status VendorStatus) VendorOrder {
	return VendorOrder{ID: "vo-1", DeliveryResponsibility: DeliveryPlatform, Status: status}
}

func TestCustomerDeliveryFollowsTheRiderThroughTheDelivery(t *testing.T) {
	start := time.Date(2026, 11, 1, 12, 0, 0, 0, time.UTC)
	rider := map[string]any{"state": "ASSIGNED", "providerFirstName": "Bisi", "providerContactMasked": "+234******0002", "vehicleLabel": "Red Honda (KJA1)"}
	facts := []deliveryFact{deliveryFactAt("MISSION_CREATED", start, nil)}

	view := deriveCustomerDelivery(platformOrder(VendorStatusPreparing), facts)
	if view == nil || view.Status != DeliverySearching || view.Rider != nil {
		t.Fatalf("searching: %+v", view)
	}

	facts = append(facts, deliveryFactAt("PROVIDER_ASSIGNED", start.Add(time.Minute), rider))
	view = deriveCustomerDelivery(platformOrder(VendorStatusPreparing), facts)
	if view.Status != DeliveryAssigned || view.Rider == nil || view.Rider.FirstName != "Bisi" ||
		view.Rider.ContactMasked != "+234******0002" || view.Rider.Vehicle != "Red Honda (KJA1)" || view.AssignedAt == nil {
		t.Fatalf("assigned: %+v rider=%+v", view, view.Rider)
	}

	facts = append(facts, deliveryFactAt("PROVIDER_ARRIVED", start.Add(5*time.Minute), nil))
	if view = deriveCustomerDelivery(platformOrder(VendorStatusReady), facts); view.Status != DeliveryAtPickup || view.ArrivedAtPickupAt == nil || view.Rider == nil {
		t.Fatalf("at pickup: %+v", view)
	}

	facts = append(facts, deliveryFactAt("PICKED_UP", start.Add(8*time.Minute), nil), deliveryFactAt("DELIVERING", start.Add(9*time.Minute), nil))
	if view = deriveCustomerDelivery(platformOrder(VendorStatusDelivering), facts); view.Status != DeliveryPickedUp || view.PickedUpAt == nil || !view.PickedUpAt.Equal(start.Add(8*time.Minute)) {
		t.Fatalf("picked up: %+v", view)
	}

	facts = append(facts, deliveryFactAt("DELIVERED", start.Add(30*time.Minute), nil))
	view = deriveCustomerDelivery(platformOrder(VendorStatusDelivered), facts)
	if view.Status != DeliveryDelivered || view.DeliveredAt == nil {
		t.Fatalf("delivered: %+v", view)
	}
	if view.Rider != nil {
		t.Fatal("rider contact must not outlive the active delivery")
	}
}

func TestCustomerDeliveryNeverRegressesOnStaleOrDuplicateFacts(t *testing.T) {
	start := time.Date(2026, 11, 1, 12, 0, 0, 0, time.UTC)
	facts := []deliveryFact{
		deliveryFactAt("PROVIDER_ASSIGNED", start, map[string]any{"providerFirstName": "Bisi"}),
		deliveryFactAt("PICKED_UP", start.Add(time.Minute), nil),
		deliveryFactAt("PROVIDER_ASSIGNED", start.Add(2*time.Minute), map[string]any{"providerFirstName": "Bisi"}),
		deliveryFactAt("PROVIDER_ARRIVED", start.Add(3*time.Minute), nil),
	}
	view := deriveCustomerDelivery(platformOrder(VendorStatusPickedUp), facts)
	if view.Status != DeliveryPickedUp || view.AssignedAt == nil || !view.AssignedAt.Equal(start) {
		t.Fatalf("stale facts moved the delivery backwards: %+v", view)
	}
}

func TestCustomerDeliveryRestartsSearchWhenTheRiderDropsOutBeforePickup(t *testing.T) {
	start := time.Date(2026, 11, 1, 12, 0, 0, 0, time.UTC)
	facts := []deliveryFact{
		deliveryFactAt("PROVIDER_ASSIGNED", start, map[string]any{"providerFirstName": "Bisi"}),
		deliveryFactAt("PROVIDER_REASSIGNED", start.Add(time.Minute), map[string]any{"state": "RETRYING"}),
	}
	view := deriveCustomerDelivery(platformOrder(VendorStatusPreparing), facts)
	if view.Status != DeliverySearching || view.Rider != nil {
		t.Fatalf("dropped rider still shown: %+v", view)
	}
	facts = append(facts, deliveryFactAt("PROVIDER_ASSIGNED", start.Add(2*time.Minute), map[string]any{"providerFirstName": "Emeka"}))
	view = deriveCustomerDelivery(platformOrder(VendorStatusPreparing), facts)
	if view.Status != DeliveryAssigned || view.Rider == nil || view.Rider.FirstName != "Emeka" {
		t.Fatalf("new rider not shown: %+v", view)
	}
}

func TestCustomerDeliveryOnlyForPlatformDeliveries(t *testing.T) {
	facts := []deliveryFact{deliveryFactAt("PROVIDER_ASSIGNED", time.Now(), map[string]any{"providerFirstName": "Bisi"})}
	own := platformOrder(VendorStatusPreparing)
	own.DeliveryResponsibility = DeliveryVendorOwn
	if deriveCustomerDelivery(own, facts) != nil {
		t.Fatal("vendor-own delivery must not show a platform rider")
	}
	if deriveCustomerDelivery(platformOrder(VendorStatusPreparing), nil) != nil {
		t.Fatal("no recorded fact means no delivery block yet")
	}
	failed := deriveCustomerDelivery(platformOrder(VendorStatusReady), append(facts, deliveryFactAt("DELIVERY_FAILED", time.Now(), nil)))
	if failed.Status != DeliveryFailed || failed.FailedAt == nil || failed.Rider != nil {
		t.Fatalf("failed delivery: %+v", failed)
	}
}

// The serialized block is snake_case and omits the rider when inactive.
func TestCustomerDeliveryJSONShape(t *testing.T) {
	at := time.Date(2026, 11, 1, 12, 0, 0, 0, time.UTC)
	raw, err := json.Marshal(VendorOrder{Delivery: &CustomerDelivery{Status: DeliveryAssigned, AssignedAt: &at,
		Rider: &CustomerRider{FirstName: "Bisi", ContactMasked: "+234******0002"}}})
	if err != nil {
		t.Fatal(err)
	}
	var decoded struct {
		Delivery map[string]any `json:"delivery"`
	}
	if err = json.Unmarshal(raw, &decoded); err != nil {
		t.Fatal(err)
	}
	rider, _ := decoded.Delivery["rider"].(map[string]any)
	if decoded.Delivery["status"] != "assigned" || decoded.Delivery["assigned_at"] == nil || rider["first_name"] != "Bisi" || rider["contact_masked"] != "+234******0002" {
		t.Fatalf("unexpected delivery JSON: %s", raw)
	}
	raw, _ = json.Marshal(VendorOrder{})
	var plain map[string]any
	_ = json.Unmarshal(raw, &plain)
	if _, present := plain["delivery"]; present {
		t.Fatal("vendor staff reads must not carry a delivery block")
	}
}

func TestDispatchInTransitMeansOnTheWay(t *testing.T) {
	eventType, updates := dispatchOrderEvent("commerce.mission.changed.v1", dispatchCommercePayload{State: "IN_TRANSIT"})
	if eventType != "DELIVERING" || !updates {
		t.Fatalf("IN_TRANSIT mapped to %q/%v, want DELIVERING", eventType, updates)
	}
	eventType, updates = dispatchOrderEvent("commerce.stop.changed.v1", dispatchCommercePayload{Status: "PICKED_UP"})
	if eventType != "PICKED_UP" || !updates {
		t.Fatalf("stop PICKED_UP mapped to %q/%v", eventType, updates)
	}
}

// dispatchCommerceTargets resolves a Dispatch fact to Vendor's own platform
// mission either by the reserved operation reference or by the canonical
// Dispatch mission reference recorded as external_ref, and never resolves an
// unrelated canonical reference.
func TestDispatchCommerceTargetsMatchesTheStoredDispatchMissionRef(t *testing.T) {
	dsn := os.Getenv("VENDOR_SERVICE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("VENDOR_SERVICE_TEST_DATABASE_URL unavailable")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	ref, parcel := seedAdministrativeDispatchReference(t, pool)
	canonical := "dcm_" + uuid.NewString()
	if _, err = pool.Exec(ctx, `UPDATE commerce_platform_mission_refs SET external_ref=$2 WHERE id=$1`, ref, canonical); err != nil {
		t.Fatal(err)
	}
	var operationRef string
	if err = pool.QueryRow(ctx, `SELECT mission_ref FROM commerce_platform_mission_refs WHERE id=$1`, ref).Scan(&operationRef); err != nil {
		t.Fatal(err)
	}
	store := NewStore(pool)

	byCanonical, err := store.dispatchCommerceTargets(ctx, "vfm_activation_operation_unknown_to_refs", canonical, []string{parcel})
	if err != nil {
		t.Fatal(err)
	}
	if len(byCanonical) != 1 || byCanonical[0].MissionSlotRef != "fixture-slot" {
		t.Fatalf("canonical mission ref did not resolve the mission: %+v", byCanonical)
	}
	byOperation, err := store.dispatchCommerceTargets(ctx, operationRef, "", nil)
	if err != nil || len(byOperation) != 1 {
		t.Fatalf("reserved operation ref no longer resolves: %+v %v", byOperation, err)
	}
	// A fact naming no parcels covers the whole mission (a nil list used to
	// bind as SQL NULL and match nothing).
	unrelated, err := store.dispatchCommerceTargets(ctx, "vfm_unrelated", "dcm_"+uuid.NewString(), []string{parcel})
	if err != nil || len(unrelated) != 0 {
		t.Fatalf("an unrelated canonical ref resolved targets: %+v %v", unrelated, err)
	}
	empty, err := store.dispatchCommerceTargets(ctx, "vfm_unrelated", "", []string{parcel})
	if err != nil || len(empty) != 0 {
		t.Fatalf("an empty canonical ref must not match missions without one: %+v %v", empty, err)
	}
}

func TestCustomerDeliveryNamesRiderChat(t *testing.T) {
	order := VendorOrder{DeliveryResponsibility: DeliveryPlatform, Status: VendorStatusAccepted}
	fact := deliveryFactAt("PROVIDER_ASSIGNED", time.Now(), map[string]any{"providerFirstName": "Bisi"})
	fact.MissionRef = "msn_1"
	view := deriveCustomerDelivery(order, []deliveryFact{fact})
	if view == nil || view.ChatReference != "dsp-msn_1" {
		t.Fatalf("chat reference = %+v", view)
	}
}

func TestOwnRiderDeliveryView(t *testing.T) {
	view := ownRiderDelivery("vm_1", "OUT_FOR_DELIVERY", "Mama Put", nil, time.Now())
	if view.Status != DeliveryPickedUp || view.ChatReference != "vm_1" || view.Rider.FirstName != "Mama Put rider" {
		t.Fatalf("view = %+v rider=%+v", view, view.Rider)
	}
	if v := ownRiderDelivery("vm_2", "ASSIGNED", "", nil, time.Now()); v.Status != DeliveryAssigned || v.Rider.FirstName != "Your rider" {
		t.Fatalf("view = %+v", v)
	}
}

func TestOwnRiderReturnProgressDoesNotExposeEndedRiderContact(t *testing.T) {
	for _, tc := range []struct{ stage, want string }{
		{"RETURNING", DeliveryReturning}, {"RETURNED", DeliveryReturned},
		{"RECEIVER_UNAVAILABLE", DeliveryFailed}, {"RETURN_REQUIRED", DeliveryFailed},
	} {
		t.Run(tc.stage, func(t *testing.T) {
			view := ownRiderDelivery("vm_return", tc.stage, "Shop", nil, time.Now())
			if view.Status != tc.want || view.Rider != nil || view.ChatReference != "" || view.UpdatedAt == nil {
				t.Fatalf("return progress = %+v", view)
			}
		})
	}
	for _, stage := range []string{"EN_ROUTE_RECEIVER", "ARRIVED_RECEIVER"} {
		view := ownRiderDelivery("vm_retry", stage, "Shop", nil, time.Now())
		if view.Status != DeliveryPickedUp || view.Rider == nil || view.ChatReference != "vm_retry" {
			t.Fatalf("receiver retry progress = %+v", view)
		}
	}
}
