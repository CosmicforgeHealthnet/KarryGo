package orders

import (
	"context"
	"errors"
	"github.com/google/uuid"
	"testing"
)

func TestHandoverBindingUsesDispatchCanonicalReference(t *testing.T) {
	m := OrderMission{ID: "vendor-mission", MissionRef: "vendor-operation", ExternalRef: "dcm_canonical", Service: LogisticsDispatch, Status: MissionAccepted}
	b, err := missionHandoverBinding(m)
	if err != nil || b.MissionRef != "dcm_canonical" || b.FulfilmentRef != m.ID {
		t.Fatalf("wrong binding: %+v %v", b, err)
	}
	m.Status = MissionFailed
	if _, err = missionHandoverBinding(m); !errors.Is(err, ErrOrderConflict) {
		t.Fatal("failed mission accepted")
	}
}
func TestHandoverPlanReferenceRemainsOrderScoped(t *testing.T) {
	pool := confidenceETATestPool(t)
	ctx := context.Background()
	parent, child, customer, _ := seedAdministrativeOrder(t, pool)
	foreignParent, foreignChild, foreignCustomer, _ := seedAdministrativeOrder(t, pool)
	slot := "pfm_" + uuid.NewString()
	seed := func(parent, child, customer string) string {
		t.Helper()
		id := "cvm_" + uuid.NewString()
		_, err := pool.Exec(ctx, `INSERT INTO commerce_order_missions(id,mission_ref,parent_order_id,customer_id,plan_mission_ref,service,vehicle_class,agreed_fee_minor,currency,status,external_ref) VALUES($1,$1,$2,$3,$4,'DISPATCH','MOTORCYCLE',500,'NGN','ACCEPTED',$5)`, id, parent, customer, slot, "dcm_"+uuid.NewString())
		if err != nil {
			t.Fatal(err)
		}
		_, err = pool.Exec(ctx, `INSERT INTO commerce_order_mission_allocations(id,mission_id,parent_order_id,vendor_order_id) VALUES($1,$2,$3,$4)`, "cvma_"+uuid.NewString(), id, parent, child)
		if err != nil {
			t.Fatal(err)
		}
		return id
	}
	own := seed(parent, child, customer)
	other := seed(foreignParent, foreignChild, foreignCustomer)
	for _, ref := range []string{own, slot} {
		m, err := loadOrderHandoverMission(ctx, pool, ref, child)
		if err != nil || m.ID != own {
			t.Fatalf("own reference failed: %s %v", ref, err)
		}
	}
	if _, err := loadOrderHandoverMission(ctx, pool, other, child); !errors.Is(err, ErrOrderNotFound) {
		t.Fatal("foreign mission escaped order scope")
	}
	if _, err := pool.Exec(ctx, `UPDATE commerce_order_missions SET status='FAILED' WHERE id=$1`, own); err != nil {
		t.Fatal(err)
	}
	if _, err := loadOrderHandoverMission(ctx, pool, slot, child); !errors.Is(err, ErrOrderNotFound) {
		t.Fatal("plan alias selected failed mission")
	}
}
