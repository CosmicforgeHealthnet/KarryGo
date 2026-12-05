package orders

import (
	"context"
	"cosmicforge/logistics/services/vendor-service/internal/features/fulfilmentgroup"
	"github.com/google/uuid"
	"testing"
	"time"
)

func TestIntegration_OwnRiderReturnTrackingSurvivesMixedOrderRead(t *testing.T) {
	pool := confidenceETATestPool(t)
	ctx := context.Background()
	parentID, childID, customerID, businessID := seedAdministrativeOrder(t, pool)
	staffID, userID := "staff_"+uuid.NewString(), "user_"+uuid.NewString()
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, query, args...); err != nil {
			t.Fatal(err)
		}
	}
	exec(`INSERT INTO vendor_users(id,email) VALUES($1,$2)`, userID, userID+"@example.test")
	exec(`INSERT INTO vendor_staff(id,vendor_id,user_id,status) VALUES($1,$2,$3,'active')`, staffID, businessID, userID)
	exec(`UPDATE commerce_vendor_orders SET delivery_responsibility='VENDOR_OWN_DELIVERY',delivery_fee_beneficiary='VENDOR',vendor_own_delivery_state='PENDING',status='DELIVERING' WHERE id=$1`, childID)
	now := time.Now().UTC()
	store := fulfilmentgroup.NewStore(pool, nil)
	group, err := store.EnsureGroup(ctx, parentID, customerID, now)
	if err != nil {
		t.Fatal(err)
	}
	unit, err := store.EnsureUnit(ctx, group, fulfilmentgroup.UnitInput{VendorOrderID: childID}, now)
	if err != nil {
		t.Fatal(err)
	}
	parcel, err := store.CreateParcel(ctx, businessID, unit.ID, fulfilmentgroup.ParcelInput{IdempotencyKey: "return-tracking-parcel", WeightGrams: 1000}, now)
	if err != nil {
		t.Fatal(err)
	}
	plan, err := store.ActivatePlan(ctx, group.ID, fulfilmentgroup.PlanInput{ExpectedVersion: 0, Reason: fulfilmentgroup.ReasonInitialPlan, DeliveryMode: fulfilmentgroup.ModeVendor, IdempotencyKey: "return-tracking-plan", Missions: []fulfilmentgroup.PlanMission{{SlotRef: "return-slot", Sequence: 1, Owner: fulfilmentgroup.OwnerVendor, Authority: fulfilmentgroup.AuthorityVendor, Currency: "NGN", ParcelIDs: []string{parcel.ID}, Stops: []fulfilmentgroup.Stop{{Sequence: 1, Type: fulfilmentgroup.StopPickup, UnitID: unit.ID}, {Sequence: 2, Type: fulfilmentgroup.StopDropoff, Address: "Test receiver"}}}}}, now)
	if err != nil {
		t.Fatal(err)
	}
	mission, err := store.EnsureVendorMission(ctx, group.ID, plan.ID, plan.Missions[0].ID, now)
	if err != nil {
		t.Fatal(err)
	}
	exec(`UPDATE commerce_vendor_missions SET assigned_staff_id=$2,assigned_at=$3,status='RETURN_REQUIRED' WHERE id=$1`, mission.ID, staffID, now)
	exec(`INSERT INTO commerce_vendor_mission_runtime(vendor_mission_id,stage,version,updated_at) VALUES($1,'RECEIVER_UNAVAILABLE',1,$2) ON CONFLICT (vendor_mission_id) DO UPDATE SET stage=EXCLUDED.stage,updated_at=EXCLUDED.updated_at`, mission.ID, now)
	service := &Service{store: &Store{db: pool}}
	for _, tc := range []struct{ stage, want string }{{"RECEIVER_UNAVAILABLE", DeliveryFailed}, {"EN_ROUTE_RECEIVER", DeliveryPickedUp}, {"RETURNING", DeliveryReturning}, {"RETURNED", DeliveryReturned}} {
		t.Run(tc.stage, func(t *testing.T) {
			status := "RETURN_REQUIRED"
			if tc.stage == "RETURNED" {
				status = "RETURNED"
			}
			exec(`UPDATE commerce_vendor_missions SET status=$2 WHERE id=$1`, mission.ID, status)
			exec(`UPDATE commerce_vendor_mission_runtime SET stage=$2 WHERE vendor_mission_id=$1`, mission.ID, tc.stage)
			parent := ParentOrder{ID: parentID, VendorOrders: []VendorOrder{{ID: childID, Status: VendorStatusDelivering, DeliveryResponsibility: DeliveryVendorOwn}, {ID: "unrelated-platform-part", Status: VendorStatusDelivering, DeliveryResponsibility: DeliveryPlatform}}}
			service.attachCustomerDelivery(ctx, &parent)
			view := parent.VendorOrders[0].Delivery
			if view == nil || view.Status != tc.want {
				t.Fatalf("customer return view=%+v", view)
			}
			if tc.stage != "EN_ROUTE_RECEIVER" && (view.Rider != nil || view.ChatReference != "") {
				t.Fatalf("ended rider contact=%+v", view)
			}
			var commercial string
			if err := pool.QueryRow(ctx, `SELECT status FROM commerce_vendor_orders WHERE id=$1`, childID).Scan(&commercial); err != nil {
				t.Fatal(err)
			}
			if commercial != "DELIVERING" {
				t.Fatalf("read changed commercial state=%s", commercial)
			}
		})
	}
}
