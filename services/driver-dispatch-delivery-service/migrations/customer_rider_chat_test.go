package migrations_test

import (
	"context"
	ridechat "cosmicforge/logistics/services/dispatch-delivery-service/internal/features/chat"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/commcontract"
)

// Customer-rider chat for directly booked deliveries (000081): trip moves
// open and close one chat per rider per booking at commit, only while chat is
// switched on, and never for a shop-order delivery. Real PostgreSQL.

type riderChatEvent struct {
	EventType string
	Version   int64
	Payload   json.RawMessage
}

func riderChatEvents(t *testing.T, pool *pgxpool.Pool, trip string) []riderChatEvent {
	t.Helper()
	rows, err := pool.Query(context.Background(), `SELECT event_type, event_version, payload FROM dispatch_chat_outbox WHERE trip_id=$1 ORDER BY event_version, event_type`, trip)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var out []riderChatEvent
	for rows.Next() {
		var e riderChatEvent
		if err := rows.Scan(&e.EventType, &e.Version, &e.Payload); err != nil {
			t.Fatal(err)
		}
		out = append(out, e)
	}
	return out
}

type riderChatFixture struct {
	pool     *pgxpool.Pool
	customer string
	riders   [2]string
}

func newRiderChatFixture(t *testing.T, pool *pgxpool.Pool) riderChatFixture {
	t.Helper()
	f := riderChatFixture{pool: pool, customer: uuid.NewString(), riders: [2]string{uuid.NewString(), uuid.NewString()}}
	for i, id := range f.riders {
		if _, err := pool.Exec(context.Background(), `INSERT INTO providers(id,phone) VALUES($1,$2)`, id, fmt.Sprintf("+23480%08d", i+1)); err != nil {
			t.Fatal(err)
		}
	}
	return f
}

func (f riderChatFixture) trip(t *testing.T) (trip, booking string) {
	t.Helper()
	ctx := context.Background()
	if err := f.pool.QueryRow(ctx, `INSERT INTO dispatch_bookings(customer_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone)
		VALUES($1,'12 Private Close',6.5,3.3,'9 Secret Way',6.6,3.4,100,'R','+2348000000000') RETURNING id::text`, f.customer).Scan(&booking); err != nil {
		t.Fatal(err)
	}
	if err := f.pool.QueryRow(ctx, `INSERT INTO trips(booking_id,provider_id,customer_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone,status)
		VALUES($1,$2,$3,'12 Private Close',6.5,3.3,'9 Secret Way',6.6,3.4,100,'R','+2348000000000','assigned') RETURNING id::text`, booking, f.riders[0], f.customer).Scan(&trip); err != nil {
		t.Fatal(err)
	}
	return trip, booking
}

func TestCustomerRiderChatFollowsTheTripAndItsRider(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	ctx := context.Background()
	if _, err := pool.Exec(ctx, `UPDATE dispatch_chat_settings SET enabled = true WHERE id`); err != nil {
		t.Fatal(err)
	}
	f := newRiderChatFixture(t, pool)
	trip, booking := f.trip(t)
	step := func(sql string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, sql, append([]any{trip}, args...)...); err != nil {
			t.Fatal(err)
		}
	}
	step(`UPDATE trips SET status='en_route_pickup' WHERE id=$1`)
	// The rider is replaced mid-trip; the new rider completes it.
	step(`UPDATE trips SET provider_id=$2 WHERE id=$1`, f.riders[1])
	step(`UPDATE trips SET status='in_progress' WHERE id=$1`)
	step(`UPDATE trips SET status='completed' WHERE id=$1`)

	got := riderChatEvents(t, pool, trip)
	first, second := booking+":"+f.riders[0], booking+":"+f.riders[1]
	want := []struct {
		event, ref string
		version    int64
	}{
		{commcontract.EventThreadOpened, first, 1},
		{commcontract.EventThreadClosed, first, 2},
		{commcontract.EventThreadOpened, second, 2},
		{commcontract.EventThreadClosed, second, 3},
	}
	if len(got) != len(want) {
		t.Fatalf("chat events: %+v", got)
	}
	for i, w := range want {
		var body struct {
			SourceRef string `json:"sourceRef"`
		}
		_ = json.Unmarshal(got[i].Payload, &body)
		if got[i].EventType != w.event || body.SourceRef != w.ref || got[i].Version != w.version {
			t.Fatalf("event %d = %s %s v%d, want %+v", i, got[i].EventType, body.SourceRef, got[i].Version, w)
		}
		for _, leak := range []string{"Private Close", "Secret Way", "+2348000000000"} {
			if strings.Contains(string(got[i].Payload), leak) {
				t.Fatalf("chat event leaks %q", leak)
			}
		}
	}
	var opened commcontract.ThreadOpened
	if err := json.Unmarshal(got[0].Payload, &opened); err != nil {
		t.Fatal(err)
	}
	if _, err := opened.Validate(); err != nil {
		t.Fatalf("communication-service would refuse the opening: %v", err)
	}
	if opened.Participants[0].ActorID != f.customer || opened.Participants[1].ActorType != commcontract.ActorDispatch {
		t.Fatalf("participants: %+v", opened.Participants)
	}
}

func TestCustomerRiderChatOffWritesNothing(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	f := newRiderChatFixture(t, pool)
	trip, _ := f.trip(t)
	if _, err := pool.Exec(context.Background(), `UPDATE trips SET status='completed' WHERE id=$1`, trip); err != nil {
		t.Fatal(err)
	}
	if n := len(riderChatEvents(t, pool, trip)); n != 0 {
		t.Fatalf("chat off still wrote %d events", n)
	}
}

// A shop order's delivery has Vendor Service's customer-rider chat: the
// mission link, written in the same transaction after the trip, keeps this
// chat silent (the trigger runs at commit).
func TestCustomerRiderChatSkipsShopOrderDeliveries(t *testing.T) {
	pool, cleanup := operationalTestPool(t)
	defer cleanup()
	ctx := context.Background()
	if _, err := pool.Exec(ctx, `UPDATE dispatch_chat_settings SET enabled = true WHERE id`); err != nil {
		t.Fatal(err)
	}
	f := newRiderChatFixture(t, pool)
	tx, err := pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer func() { _ = tx.Rollback(ctx) }()
	var booking, trip string
	if err = tx.QueryRow(ctx, `INSERT INTO dispatch_bookings(customer_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone)
		VALUES($1,'A',6.5,3.3,'B',6.6,3.4,100,'R','+2348000000000') RETURNING id::text`, f.customer).Scan(&booking); err != nil {
		t.Fatal(err)
	}
	if err = tx.QueryRow(ctx, `INSERT INTO trips(booking_id,provider_id,customer_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,fare_amount,receiver_name,receiver_phone,status)
		VALUES($1,$2,$3,'A',6.5,3.3,'B',6.6,3.4,100,'R','+2348000000000','assigned') RETURNING id::text`, booking, f.riders[0], f.customer).Scan(&trip); err != nil {
		t.Fatal(err)
	}
	ref := "op-" + uuid.NewString()
	if _, err = tx.Exec(ctx, `INSERT INTO commerce_missions(mission_ref,parent_order_ref,vendor_order_refs,customer_id,booking_id,agreed_fee_minor,status,operation_ref,canonical_ref)
		VALUES($1,'order','{vendor-order}',$2,$3,500,'accepted',$1,$4)`, "m-"+trip, f.customer, booking, ref); err != nil {
		t.Fatal(err)
	}
	if err = tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	// The worker sees the mission link and never sends the chat.
	sent := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Other tests' rows share the database; count only this job's.
		body, _ := io.ReadAll(r.Body)
		if strings.Contains(string(body), booking) {
			sent++
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()
	worker := &ridechat.OutboxWorker{DB: pool, URL: server.URL, Secret: []byte("0123456789abcdef0123456789abcdef")}
	if err = worker.RunBatch(ctx); err != nil {
		t.Fatal(err)
	}
	var skipped int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM dispatch_chat_outbox WHERE trip_id=$1 AND delivered_at IS NOT NULL AND last_error LIKE 'skipped%'`, trip).Scan(&skipped); err != nil {
		t.Fatal(err)
	}
	if sent != 0 || skipped == 0 {
		t.Fatalf("shop-order delivery chat: %d sent, %d skipped", sent, skipped)
	}
}
