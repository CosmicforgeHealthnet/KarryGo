package outbox

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/driver-service/taxi/internal/database"
	"cosmicforge/logistics/shared/go/commcontract"
	sharedoutbox "cosmicforge/logistics/shared/go/outbox"
)

// Customer-driver chat (migration 032): booking moves open and close one chat
// per driver per ride, in the same transaction, only when chat is switched
// on. Real PostgreSQL.

func chatDB(t *testing.T, on bool) *pgxpool.Pool {
	t.Helper()
	_ = testDB(t) // applies migrations once
	var options []database.PoolOption
	if on {
		options = append(options, database.WithSessionSetting(database.ChatFeedSetting, "on"))
	}
	pool, err := database.NewPool(context.Background(), os.Getenv("TAXI_TEST_DATABASE_URL"), options...)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return pool
}

type chatRow struct {
	ID, EventType string
	Version       int64
	Body          json.RawMessage
}

func chatRows(t *testing.T, db *pgxpool.Pool, bookingID string) []chatRow {
	t.Helper()
	rows, err := db.Query(context.Background(), `SELECT id::text, event_type, (payload->>'version')::bigint, payload->'body'
		FROM taxi_outbox WHERE target = 'communication-service' AND aggregate_id = $1 ORDER BY (payload->>'version')::bigint, event_type DESC`, bookingID)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	var out []chatRow
	for rows.Next() {
		var r chatRow
		if err := rows.Scan(&r.ID, &r.EventType, &r.Version, &r.Body); err != nil {
			t.Fatal(err)
		}
		out = append(out, r)
	}
	return out
}

func TestTaxiChatFollowsTheRideAndItsDriver(t *testing.T) {
	db := chatDB(t, true)
	ctx := context.Background()
	f := newFeedFixture(t, db)
	second := uuid.NewString()
	if _, err := db.Exec(ctx, `INSERT INTO taxi_providers(id,phone) VALUES($1,$2)`, second, "+234"+second[:10]); err != nil {
		t.Fatal(err)
	}
	ride := f.booking(t)
	step := func(sql string, args ...any) {
		t.Helper()
		if _, err := db.Exec(ctx, sql, append([]any{ride}, args...)...); err != nil {
			t.Fatal(err)
		}
	}
	step(`UPDATE taxi_bookings SET status='awaiting_acceptance', provider_id=$2 WHERE id=$1`, f.provider)
	if n := len(chatRows(t, db, ride)); n != 0 {
		t.Fatalf("an offered ride opened %d chat events", n)
	}
	step(`UPDATE taxi_bookings SET status='accepted' WHERE id=$1`)
	step(`UPDATE taxi_bookings SET status='en_route_pickup' WHERE id=$1`)
	// The driver drops out; the next driver takes the ride and finishes it.
	step(`UPDATE taxi_bookings SET status='pending_match', provider_id=NULL WHERE id=$1`)
	step(`UPDATE taxi_bookings SET status='accepted', provider_id=$2 WHERE id=$1`, second)
	step(`UPDATE taxi_bookings SET status='in_progress' WHERE id=$1`)
	step(`UPDATE taxi_bookings SET status='completed' WHERE id=$1`)

	got := chatRows(t, db, ride)
	firstRef, secondRef := ride+":"+f.provider, ride+":"+second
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
			Reason    string `json:"reason"`
		}
		_ = json.Unmarshal(got[i].Body, &body)
		if got[i].EventType != w.event || body.SourceRef != w.ref || got[i].Version != w.version {
			t.Fatalf("event %d = %s %s v%d, want %+v", i, got[i].EventType, body.SourceRef, got[i].Version, w)
		}
	}
	var opened commcontract.ThreadOpened
	if err := json.Unmarshal(got[0].Body, &opened); err != nil {
		t.Fatal(err)
	}
	if _, err := opened.Validate(); err != nil {
		t.Fatalf("communication-service would refuse the opening: %v", err)
	}
	var dropped, finished commcontract.ThreadClosed
	_ = json.Unmarshal(got[1].Body, &dropped)
	_ = json.Unmarshal(got[3].Body, &finished)
	if dropped.Reason != commcontract.CloseCancelled || finished.Reason != commcontract.CloseCompleted {
		t.Fatalf("close reasons: %s, %s", dropped.Reason, finished.Reason)
	}
	for _, r := range got {
		for _, leak := range []string{"845000", "+2348000000000", "call me"} {
			if strings.Contains(string(r.Body), leak) {
				t.Fatalf("chat event leaks %q: %s", leak, r.Body)
			}
		}
	}

	// The destination delivers it as a signed platform envelope.
	var envelope sharedoutbox.Envelope
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(raw, &envelope)
		if r.URL.Path != CommunicationEventsPath || r.Header.Get("X-Service-Signature") == "" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()
	dest := CommunicationDestination{BaseURL: server.URL, ServiceName: "driver-taxi-service", Secret: []byte("0123456789abcdef0123456789abcdef")}
	payload, _ := json.Marshal(map[string]any{"version": got[0].Version, "body": got[0].Body})
	if err := dest.Deliver(ctx, Record{ID: got[0].ID, EventType: got[0].EventType, Payload: payload, OccurredAt: time.Now(), IdempotencyKey: "k"}); err != nil {
		t.Fatal(err)
	}
	if envelope.Producer != "driver-taxi-service" || envelope.AggregateVersion != 1 || envelope.EventType != commcontract.EventThreadOpened {
		t.Fatalf("envelope: %+v", envelope)
	}
}

func TestTaxiChatOffWritesNothing(t *testing.T) {
	db := chatDB(t, false)
	f := newFeedFixture(t, db)
	ride := f.booking(t)
	if _, err := db.Exec(context.Background(), `UPDATE taxi_bookings SET status='accepted', provider_id=$2 WHERE id=$1`, ride, f.provider); err != nil {
		t.Fatal(err)
	}
	if n := len(chatRows(t, db, ride)); n != 0 {
		t.Fatalf("chat off still wrote %d events", n)
	}
	var version int64
	if err := db.QueryRow(context.Background(), `SELECT chat_version FROM taxi_bookings WHERE id=$1`, ride).Scan(&version); err != nil || version != 0 {
		t.Fatalf("chat off moved the version to %d: %v", version, err)
	}
}

func TestTaxiChatOpensForARideCreatedAssigned(t *testing.T) {
	db := chatDB(t, true)
	ctx := context.Background()
	f := newFeedFixture(t, db)
	ride := uuid.NewString()
	if _, err := db.Exec(ctx, `INSERT INTO taxi_bookings
		(id,customer_id,market_id,operating_zone_id,vehicle_class,status,fare_estimate_kobo,provider_id)
		VALUES($1,gen_random_uuid(),$2,$3,'economy','accepted',845000,$4)`, ride, f.market, f.zone, f.provider); err != nil {
		t.Fatal(err)
	}
	got := chatRows(t, db, ride)
	if len(got) != 1 || got[0].EventType != commcontract.EventThreadOpened || got[0].Version != 1 {
		t.Fatalf("chat events: %+v", got)
	}
}
