package fulfilmentgroup

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/google/uuid"

	vendorevents "cosmicforge/logistics/services/vendor-service/internal/events"
	"cosmicforge/logistics/shared/go/commcontract"
)

type outboxEnvelope struct {
	EventType        string          `json:"eventType"`
	AggregateVersion int64           `json:"aggregateVersion"`
	Producer         string          `json:"producer"`
	Payload          json.RawMessage `json:"payload"`
}

func chatEvents(t *testing.T, fixture vendorDeliveryRuntimeFixture, eventType string) []outboxEnvelope {
	t.Helper()
	rows, err := fixture.store.db.Query(context.Background(),
		`SELECT payload FROM vendor_outbox WHERE event_type = $1 AND payload->'payload'->>'sourceRef' = $2 ORDER BY created_at`, eventType, fixture.mission.ID)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var out []outboxEnvelope
	for rows.Next() {
		var raw []byte
		if err := rows.Scan(&raw); err != nil {
			t.Fatal(err)
		}
		var env outboxEnvelope
		if err := json.Unmarshal(raw, &env); err != nil {
			t.Fatal(err)
		}
		out = append(out, env)
	}
	return out
}

// Assigning the branch's own rider opens the branch-rider and customer-rider
// chats in the assignment's transaction; replacing the rider moves both.
func TestIntegration_RiderChatsOpenAndFollowTheRider(t *testing.T) {
	fixture := seedVendorDeliveryRuntime(t, 2)
	fixture.store = NewStore(fixture.store.db, vendorevents.NewDomainPublisher(vendorevents.NewOutboxRepository(fixture.store.db)))
	ctx := context.Background()
	var customerID string
	if err := fixture.store.db.QueryRow(ctx, `SELECT g.customer_id FROM commerce_vendor_missions m JOIN commerce_fulfilment_groups g ON g.id = m.group_id WHERE m.id = $1`, fixture.mission.ID).Scan(&customerID); err != nil {
		t.Fatal(err)
	}

	assigned, err := fixture.store.AssignEligibleVendorRider(ctx, fixture.businessID, fixture.mission.ID, fixture.riderStaffIDs[0], fixture.ownerStaffID, "assign_"+uuid.NewString(), fixture.mission.Version, time.Now().UTC())
	if err != nil {
		t.Fatal(err)
	}
	opened := chatEvents(t, fixture, commcontract.EventThreadOpened)
	if len(opened) != 2 {
		t.Fatalf("opened %d chats, want branch-rider and customer-rider", len(opened))
	}
	kinds := map[string]commcontract.ThreadOpened{}
	for _, env := range opened {
		if env.Producer != "vendor-service" || env.AggregateVersion != assigned.Version {
			t.Fatalf("envelope %+v, want producer vendor-service at version %d", env, assigned.Version)
		}
		var ev commcontract.ThreadOpened
		if err := json.Unmarshal(env.Payload, &ev); err != nil {
			t.Fatal(err)
		}
		if _, err := ev.Validate(); err != nil {
			t.Fatalf("communication-service would refuse %s: %v", ev.Kind, err)
		}
		kinds[ev.Kind] = ev
	}
	vr, cr := kinds[commcontract.KindVendorRider], kinds[commcontract.KindCustomerRider]
	who := func(ev commcontract.ThreadOpened, slot string) commcontract.Participant {
		for _, p := range ev.Participants {
			if p.Slot == slot {
				return p
			}
		}
		return commcontract.Participant{}
	}
	if b := who(vr, commcontract.SlotVendor); b.ActorID != fixture.branchID || b.DisplayName != "Runtime Branch" {
		t.Fatalf("branch side %+v", b)
	}
	if c := who(cr, commcontract.SlotCustomer); c.ActorID != customerID || c.ActorType != commcontract.ActorCustomer {
		t.Fatalf("customer side %+v", c)
	}
	for _, ev := range []commcontract.ThreadOpened{vr, cr} {
		if r := who(ev, commcontract.SlotRider); r.ActorID != fixture.riderStaffIDs[0] || r.ActorType != commcontract.ActorVendorRider {
			t.Fatalf("%s rider %+v", ev.Kind, r)
		}
	}

	// Before pickup the branch can hand the delivery to another rider.
	if _, err := fixture.store.AssignEligibleVendorRider(ctx, fixture.businessID, fixture.mission.ID, fixture.riderStaffIDs[1], fixture.ownerStaffID, "assign_"+uuid.NewString(), assigned.Version, time.Now().UTC()); err != nil {
		t.Fatal(err)
	}
	swapped := chatEvents(t, fixture, commcontract.EventParticipantSet)
	if len(swapped) != 2 {
		t.Fatalf("swapped %d chats, want 2", len(swapped))
	}
	for _, env := range swapped {
		var ev commcontract.ParticipantSet
		if err := json.Unmarshal(env.Payload, &ev); err != nil {
			t.Fatal(err)
		}
		if ev.Participant.ActorID != fixture.riderStaffIDs[1] {
			t.Fatalf("%s swapped to %s", ev.Kind, ev.Participant.ActorID)
		}
		if env.AggregateVersion <= assigned.Version {
			t.Fatal("the swap must carry a newer version than the opening")
		}
	}
	if n := len(chatEvents(t, fixture, commcontract.EventThreadClosed)); n != 0 {
		t.Fatalf("%d chats closed while the delivery is live", n)
	}
}
