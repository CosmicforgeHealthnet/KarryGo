package privateexecution

import (
	"context"
	haulchat "cosmicforge/logistics/services/driver-service/hauling/internal/features/chat"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/driver-service/hauling/internal/database"
	"cosmicforge/logistics/shared/go/commcontract"
)

// Customer-driver chat (migration 037): booking moves open and close one chat
// per driver per booking at commit, only when chat is switched on, and never
// for a fleet's private job. Real PostgreSQL.

func chatPool(t *testing.T, on bool) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("HAULING_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("HAULING_TEST_DATABASE_URL is required")
	}
	var options []database.PoolOption
	if on {
		options = append(options, database.WithSessionSetting(database.ChatFeedSetting, "on"))
	}
	pool, err := database.NewPool(context.Background(), dsn, options...)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	_, file, _, _ := runtime.Caller(0)
	previous, _ := os.Getwd()
	if err = os.Chdir(filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", ".."))); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = os.Chdir(previous) }()
	if err = database.ApplyMigrations(context.Background(), pool); err != nil {
		t.Fatalf("apply migrations: %v", err)
	}
	return pool
}

type chatEvent struct {
	EventType string
	Version   int64
	Payload   json.RawMessage
}

func chatEvents(t *testing.T, pool *pgxpool.Pool, bookingID string) []chatEvent {
	t.Helper()
	rows, err := pool.Query(context.Background(), `SELECT event_type, event_version, payload FROM hauling_domain_outbox
		WHERE target='communication-service' AND aggregate_id=$1 ORDER BY event_version, event_type DESC`, bookingID)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var out []chatEvent
	for rows.Next() {
		var e chatEvent
		if err := rows.Scan(&e.EventType, &e.Version, &e.Payload); err != nil {
			t.Fatal(err)
		}
		out = append(out, e)
	}
	return out
}

func truckDriver(t *testing.T, pool *pgxpool.Pool) string {
	t.Helper()
	id := uuid.NewString()
	if _, err := pool.Exec(context.Background(), `INSERT INTO truck_providers(id,phone,email,status,onboarding_status,service_type)
		VALUES($1,$2,$3,'active','complete','hauling')`, id, "+234"+id[:10], id+"@example.invalid"); err != nil {
		t.Fatal(err)
	}
	return id
}

func TestHaulingChatFollowsTheBookingAndItsDriver(t *testing.T) {
	pool := chatPool(t, true)
	ctx := context.Background()
	first, second := truckDriver(t, pool), truckDriver(t, pool)
	booking := uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO haulage_bookings
		(id,customer_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,
		 cargo_type,cargo_weight_kg,helper_count,fare_estimate_kobo,status)
		VALUES($1,gen_random_uuid(),'12 Private Close',6.52,3.37,'9 Secret Way',6.43,3.42,'general',750,2,1250000,'pending_match')`, booking); err != nil {
		t.Fatal(err)
	}
	step := func(sql string, args ...any) {
		t.Helper()
		if _, err := pool.Exec(ctx, sql, append([]any{booking}, args...)...); err != nil {
			t.Fatal(err)
		}
	}
	step(`UPDATE haulage_bookings SET status='accepted', provider_id=$2 WHERE id=$1`, first)
	step(`UPDATE haulage_bookings SET status='en_route_pickup' WHERE id=$1`)
	// The first driver drops out; the second takes the haul and delivers it.
	step(`UPDATE haulage_bookings SET status='pending_match', provider_id=NULL WHERE id=$1`)
	step(`UPDATE haulage_bookings SET status='accepted', provider_id=$2 WHERE id=$1`, second)
	step(`UPDATE haulage_bookings SET status='picked_up' WHERE id=$1`)
	step(`UPDATE haulage_bookings SET status='delivered' WHERE id=$1`)
	step(`UPDATE haulage_bookings SET status='completed' WHERE id=$1`)

	got := chatEvents(t, pool, booking)
	firstRef, secondRef := booking+":"+first, booking+":"+second
	want := []struct {
		event, ref string
		version    int64
	}{
		{commcontract.EventThreadOpened, firstRef, 1},
		{commcontract.EventThreadClosed, firstRef, 2},
		{commcontract.EventThreadOpened, secondRef, 3},
		{commcontract.EventThreadClosed, secondRef, 4},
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
		for _, leak := range []string{"Private Close", "Secret Way", "1250000"} {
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
	if opened.Participants[1].ActorType != commcontract.ActorTruck || opened.Participants[1].ActorID != first {
		t.Fatalf("driver: %+v", opened.Participants[1])
	}
	var delivered commcontract.ThreadClosed
	_ = json.Unmarshal(got[3].Payload, &delivered)
	if delivered.Reason != commcontract.CloseCompleted {
		t.Fatalf("a delivered haul closes as completed, got %s", delivered.Reason)
	}
}

// A fleet's private job writes its booking before the mapping in one
// transaction; the chat worker sees the mapping after commit and never sends
// the chat.
func TestHaulingChatSkipsAFleetsPrivateJob(t *testing.T) {
	pool := chatPool(t, true)
	in := validHaulingPrivateInput()
	seedHaulingAuthority(t, pool, in)
	created, err := NewService(NewRepository(pool), acceptedVerifier{verifierFor(in)}, true, false).Create(context.Background(), in)
	if err != nil {
		t.Fatal(err)
	}
	sent := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Other tests' rows share the database; count only this job's.
		body, _ := io.ReadAll(r.Body)
		if strings.Contains(string(body), created.CanonicalBookingID) {
			sent++
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()
	worker := &haulchat.OutboxWorker{DB: pool, URL: server.URL, Secret: []byte("0123456789abcdef0123456789abcdef")}
	if err := worker.RunBatch(context.Background()); err != nil {
		t.Fatal(err)
	}
	var pending int
	if err := pool.QueryRow(context.Background(), `SELECT count(*) FROM hauling_domain_outbox WHERE target='communication-service'
		AND aggregate_id=$1 AND (delivered_at IS NULL OR last_error NOT LIKE 'skipped%')`, created.CanonicalBookingID).Scan(&pending); err != nil {
		t.Fatal(err)
	}
	if sent != 0 || pending != 0 {
		t.Fatalf("private job chat: %d sent, %d not skipped", sent, pending)
	}
}

func TestHaulingChatOffWritesNothing(t *testing.T) {
	pool := chatPool(t, false)
	driver := truckDriver(t, pool)
	booking := uuid.NewString()
	ctx := context.Background()
	if _, err := pool.Exec(ctx, `INSERT INTO haulage_bookings
		(id,customer_id,pickup_address,pickup_lat,pickup_lng,dropoff_address,dropoff_lat,dropoff_lng,cargo_type,cargo_weight_kg,status)
		VALUES($1,gen_random_uuid(),'a',6.5,3.3,'b',6.4,3.4,'general',100,'pending_match')`, booking); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `UPDATE haulage_bookings SET status='accepted', provider_id=$2 WHERE id=$1`, booking, driver); err != nil {
		t.Fatal(err)
	}
	if n := len(chatEvents(t, pool, booking)); n != 0 {
		t.Fatalf("chat off still wrote %d events", n)
	}
}
