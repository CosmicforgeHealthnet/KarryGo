package orders

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	"github.com/google/uuid"

	vendorevents "cosmicforge/logistics/services/vendor-service/internal/events"
	"cosmicforge/logistics/shared/go/commcontract"
)

// A Karryam rider's assignment, replacement and delivery, as Dispatch reports
// them, open, move and close the vendor-rider and customer-rider chats in the
// real outbox, and every event passes the communication contract.
func TestIntegration_PlatformRiderChatsFollowDispatch(t *testing.T) {
	pool := confidenceETATestPool(t)
	ctx := context.Background()
	outbox := vendorevents.NewDomainPublisher(vendorevents.NewOutboxRepository(pool))
	suffix := uuid.NewString()[:8]
	businessID, branchID := "biz_chat_"+suffix, "br_chat_"+suffix
	ownerUser, ownerStaff := "user_chat_"+suffix, "staff_chat_"+suffix
	if _, err := pool.Exec(ctx, `INSERT INTO vendor_users(id,email) VALUES($1,$2)`, ownerUser, ownerUser+"@example.test"); err != nil {
		t.Fatalf("seed owner user: %v", err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO vendor_staff(id,vendor_id,user_id,status) VALUES($1,$2,$3,'active')`, ownerStaff, businessID, ownerUser); err != nil {
		t.Fatalf("seed owner staff: %v", err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO vendor_businesses(id,legal_name,status,owner_ref,currency,timezone) VALUES($1,'Chat Test Ltd','ACTIVE',$2,'NGN','Africa/Lagos')`, businessID, ownerStaff); err != nil {
		t.Fatalf("seed business: %v", err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO vendor_branches(id,business_id,display_name,address_line1,city,region,country_code,latitude,longitude,timezone,status) VALUES($1,$2,'Lekki','1 Chat Road','Lagos','Lagos','NG',6.5,3.4,'Africa/Lagos','ACTIVE')`, branchID, businessID); err != nil {
		t.Fatalf("seed branch: %v", err)
	}
	order := VendorOrder{ID: "vo_chat_" + suffix, CustomerID: "cus_chat_" + suffix, BusinessID: businessID, BranchID: branchID}
	mission := "slot_" + suffix
	riderA, riderB := uuid.NewString(), uuid.NewString()

	apply := func(eventType string, version int64, payload map[string]any) {
		t.Helper()
		raw, _ := json.Marshal(payload)
		tx, err := pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback(ctx) //nolint:errcheck
		if err := appendPlatformRiderChatEvents(ctx, tx, outbox, LogisticsOrderEvent{
			EventID: uuid.NewString(), MissionRef: mission, Source: LogisticsDispatch, EventType: eventType,
			SourceVersion: version, OccurredAt: time.Now().UTC(), Payload: raw,
		}, order); err != nil {
			t.Fatal(err)
		}
		if err := tx.Commit(ctx); err != nil {
			t.Fatal(err)
		}
	}
	apply("PROVIDER_ASSIGNED", 3, map[string]any{"providerRef": riderA, "providerFirstName": "Tunde", "providerContactMasked": "080****4567"})
	apply("PICKED_UP", 4, map[string]any{"providerRef": riderA})
	apply("PROVIDER_REASSIGNED", 5, map[string]any{"providerRef": riderB, "providerFirstName": "Sola"})
	apply("DELIVERED", 6, map[string]any{})

	rows, err := pool.Query(ctx, `SELECT payload FROM vendor_outbox
		WHERE event_type LIKE 'communication.%' AND payload->'payload'->>'sourceRef' IN ($1, $2) ORDER BY created_at, payload->'payload'->>'kind'`, order.ID, "dsp-"+mission)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	type env struct {
		EventType        string          `json:"eventType"`
		AggregateVersion int64           `json:"aggregateVersion"`
		Payload          json.RawMessage `json:"payload"`
	}
	var got []string
	var riders []string
	for rows.Next() {
		var raw []byte
		if err := rows.Scan(&raw); err != nil {
			t.Fatal(err)
		}
		var e env
		_ = json.Unmarshal(raw, &e)
		switch e.EventType {
		case commcontract.EventThreadOpened:
			var p commcontract.ThreadOpened
			_ = json.Unmarshal(e.Payload, &p)
			if _, err := p.Validate(); err != nil {
				t.Fatalf("contract refuses %s: %v", p.Kind, err)
			}
			for _, part := range p.Participants {
				if part.Slot == commcontract.SlotRider {
					riders = append(riders, part.ActorID+"/"+part.DisplayName)
					if part.ActorType != commcontract.ActorDispatch {
						t.Fatalf("rider type %s", part.ActorType)
					}
				}
				if part.Slot == commcontract.SlotVendor && (part.ActorID != branchID || part.DisplayName != "Lekki") {
					t.Fatalf("vendor side %+v", part)
				}
				if part.Slot == commcontract.SlotCustomer && part.ActorID != order.CustomerID {
					t.Fatalf("customer side %+v", part)
				}
			}
			got = append(got, "open "+p.Kind)
		case commcontract.EventThreadClosed:
			var p commcontract.ThreadClosed
			_ = json.Unmarshal(e.Payload, &p)
			if _, err := p.Validate(); err != nil || p.Reason != commcontract.CloseCompleted {
				t.Fatalf("close %+v %v", p, err)
			}
			got = append(got, "close "+p.Kind)
		default:
			t.Fatalf("unexpected %s", e.EventType)
		}
	}
	want := []string{"open CUSTOMER_RIDER", "open VENDOR_RIDER", "open CUSTOMER_RIDER", "open VENDOR_RIDER", "close CUSTOMER_RIDER", "close VENDOR_RIDER"}
	if len(got) != len(want) {
		t.Fatalf("events %v, want %v", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("events %v, want %v", got, want)
		}
	}
	if riders[0] != riderA+"/Tunde" || riders[2] != riderB+"/Sola" {
		t.Fatalf("riders %v: the reassignment must put Sola in both chats", riders)
	}
}

// The own-rider read runs against the real schema (columns and joins).
func TestIntegration_OwnRiderDeliveriesQuery(t *testing.T) {
	pool := confidenceETATestPool(t)
	got, err := (&Store{db: pool}).ownRiderDeliveries(context.Background(), []string{"vo_missing_" + uuid.NewString()[:8]})
	if err != nil || len(got) != 0 {
		t.Fatalf("own rider read = %v, %v", got, err)
	}
}
