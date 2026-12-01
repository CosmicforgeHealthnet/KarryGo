package threadusecases

// Postgres-backed tests of the real store, inbox and migrations. They run only
// when COMMUNICATION_TEST_DATABASE_URL names a database whose name ends in
// _test, and they wipe that database's public schema first.

import (
	"context"
	"encoding/json"
	"net/url"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/communication-service/internal/database"
	"cosmicforge/logistics/services/communication-service/internal/events"
	threadmodels "cosmicforge/logistics/services/communication-service/internal/features/threads/models"
	threadrepositories "cosmicforge/logistics/services/communication-service/internal/features/threads/repositories"
	"cosmicforge/logistics/shared/go/commcontract"
	"cosmicforge/logistics/shared/go/outbox"
)

func testPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	raw := os.Getenv("COMMUNICATION_TEST_DATABASE_URL")
	if raw == "" {
		t.Skip("COMMUNICATION_TEST_DATABASE_URL is not set")
	}
	u, err := url.Parse(raw)
	if err != nil || !strings.HasSuffix(strings.TrimPrefix(u.Path, "/"), "_test") {
		t.Fatal("COMMUNICATION_TEST_DATABASE_URL must name a database ending in _test")
	}
	ctx := context.Background()
	pool, err := database.NewPool(ctx, raw)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if _, err := pool.Exec(ctx, `DROP SCHEMA public CASCADE; CREATE SCHEMA public`); err != nil {
		t.Fatal(err)
	}
	if err := database.ApplyMigrations(ctx, pool, "../../../../migrations"); err != nil {
		t.Fatal(err)
	}
	return pool
}

type dbRig struct {
	pool  *pgxpool.Pool
	svc   *Service
	store *threadrepositories.Store
	cf    *fakeCF
	now   time.Time
}

func newDBRig(t *testing.T) *dbRig {
	pool := testPool(t)
	r := &dbRig{pool: pool, store: threadrepositories.NewStore(), cf: newFakeCF(), now: time.Now().UTC()}
	r.svc = NewService(Options{
		DB: pool,
		Tx: func(ctx context.Context, fn func(q database.Querier) error) error {
			return database.WithinTx(ctx, pool, func(tx pgx.Tx) error { return fn(tx) })
		},
		Store: r.store, Inbox: events.NewInbox(pool), CFMeet: r.cf,
		Retention:   threadmodels.Retention{View: 30 * 24 * time.Hour, Keep: 90 * 24 * time.Hour},
		ActorOwners: DefaultActorOwners(),
		Now:         func() time.Time { return r.now },
	})
	return r
}

func envelope(t *testing.T, producer, eventType string, version int64, payload any) []byte {
	t.Helper()
	env, err := outbox.NewEnvelope(producer, eventType, "order", "o1", version, payload)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(env)
	return raw
}

func (r *dbRig) deliver(t *testing.T, producer, eventType string, version int64, payload any) string {
	t.Helper()
	out, err := r.svc.HandleEvent(context.Background(), producer, envelope(t, producer, eventType, version, payload))
	if err != nil {
		t.Fatalf("%s: %v", eventType, err)
	}
	return out
}

func (r *dbRig) scalar(t *testing.T, sql string, args ...any) int {
	t.Helper()
	var n int
	if err := r.pool.QueryRow(context.Background(), sql, args...).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func (r *dbRig) syncAll(t *testing.T) {
	t.Helper()
	// Leases push next_sync_at forward; make every due thread claimable now.
	r.pool.Exec(context.Background(), `UPDATE comm_threads SET next_sync_at = now() - interval '1 second'`)
	if _, err := r.svc.SyncPass(context.Background(), 50); err != nil {
		t.Fatal(err)
	}
	var errs int
	r.pool.QueryRow(context.Background(), `SELECT count(*) FROM comm_threads WHERE last_sync_error IS NOT NULL`).Scan(&errs)
	if errs != 0 {
		var code string
		r.pool.QueryRow(context.Background(), `SELECT last_sync_error FROM comm_threads WHERE last_sync_error IS NOT NULL LIMIT 1`).Scan(&code)
		t.Fatalf("sync error: %s", code)
	}
}

func TestDBFullLifecycle(t *testing.T) {
	r := newDBRig(t)
	ctx := context.Background()
	if out := r.deliver(t, "driver-dispatch-delivery-service", commcontract.EventThreadOpened, 1, riderOpened()); out != OutcomeApplied {
		t.Fatalf("open: %s", out)
	}
	r.syncAll(t)
	if n := r.scalar(t, `SELECT count(*) FROM comm_threads WHERE cfmeet_conversation_id IS NOT NULL AND synced_generation = desired_generation`); n != 1 {
		t.Fatalf("synced threads = %d", n)
	}
	var threadID string
	r.pool.QueryRow(ctx, `SELECT id FROM comm_threads`).Scan(&threadID)

	if _, err := r.svc.IssueSession(ctx, "customer-service", SessionRequest{ActorType: commcontract.ActorCustomer, ActorID: "cus_1", DisplayName: "Ada"}); err != nil {
		t.Fatal(err)
	}
	if _, err := r.svc.PlaceCall(ctx, "driver-dispatch-delivery-service", CallRequest{ThreadID: threadID, ActorType: commcontract.ActorDispatch, ActorID: "rid_1",
		EndpointID: "11111111-1111-4111-8111-111111111111", RequestKey: "k1"}); err != nil {
		t.Fatalf("call: %v", err)
	}

	// Swap the rider.
	r.deliver(t, "driver-dispatch-delivery-service", commcontract.EventParticipantSet, 2, commcontract.ParticipantSet{Kind: commcontract.KindCustomerRider, SourceRef: "del_1",
		Participant: commcontract.Participant{Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch, ActorID: "rid_2", DisplayName: "Sola"}})
	r.syncAll(t)
	if n := r.scalar(t, `SELECT count(*) FROM comm_thread_members WHERE state = 'ACTIVE' AND slot = 'rider'`); n != 1 {
		t.Fatalf("active riders = %d", n)
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_thread_members WHERE actor_id = 'rid_1' AND state = 'REMOVED' AND removed_at IS NOT NULL`); n != 1 {
		t.Fatal("old rider not kept as REMOVED")
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_calls WHERE state = 'ENDED'`); n != 1 {
		t.Fatal("old rider's call not ended")
	}

	// Close, then the stale assignment arrives late.
	r.deliver(t, "driver-dispatch-delivery-service", commcontract.EventThreadClosed, 3, commcontract.ThreadClosed{Kind: commcontract.KindCustomerRider, SourceRef: "del_1", Reason: commcontract.CloseCompleted})
	if out := r.deliver(t, "driver-dispatch-delivery-service", commcontract.EventParticipantSet, 2, commcontract.ParticipantSet{Kind: commcontract.KindCustomerRider, SourceRef: "del_1",
		Participant: commcontract.Participant{Slot: commcontract.SlotRider, ActorType: commcontract.ActorDispatch, ActorID: "rid_9", DisplayName: "Late"}}); out != OutcomeIgnored {
		t.Fatalf("late event after close: %s", out)
	}
	r.syncAll(t)
	threads, err := r.svc.ListThreads(ctx, "customer-service", commcontract.ActorCustomer, "cus_1")
	if err != nil || len(threads) != 1 || threads[0].CanMessage {
		t.Fatalf("customer list after close: %+v %v", threads, err)
	}

	// Day 30 and day 90.
	r.now = r.now.Add(31 * 24 * time.Hour)
	if n, err := r.svc.RetentionPass(ctx, 50); err != nil || n != 1 {
		t.Fatalf("retention %d %v", n, err)
	}
	r.syncAll(t)
	if threads, _ := r.svc.ListThreads(ctx, "customer-service", commcontract.ActorCustomer, "cus_1"); len(threads) != 0 {
		t.Fatal("listed after 30 days")
	}
	r.now = r.now.Add(60 * 24 * time.Hour)
	if n, err := r.svc.PurgePass(ctx, 50); err != nil || n != 1 {
		t.Fatalf("purge %d %v", n, err)
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_threads WHERE state = 'PURGED'`); n != 1 {
		t.Fatal("not purged")
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_thread_members`); n != 0 {
		t.Fatal("purged thread kept its members")
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_access_log WHERE action IN ('SESSION_ISSUED', 'CALL_PLACED')`); n != 2 {
		t.Fatalf("access log entries = %d", n)
	}
}

func TestDBConcurrentDeliveriesMakeOneThread(t *testing.T) {
	r := newDBRig(t)
	raw := envelope(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	var wg sync.WaitGroup
	results := make(chan string, 10)
	for i := 0; i < 10; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			out, err := r.svc.HandleEvent(context.Background(), "vendor-service", raw)
			if err != nil {
				results <- "ERR " + err.Error()
				return
			}
			results <- out
		}()
	}
	wg.Wait()
	close(results)
	applied := 0
	for out := range results {
		switch out {
		case OutcomeApplied:
			applied++
		case OutcomeDuplicate:
		default:
			t.Errorf("unexpected outcome %s", out)
		}
	}
	if applied != 1 {
		t.Fatalf("%d deliveries applied, want 1", applied)
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_threads`); n != 1 {
		t.Fatalf("%d threads", n)
	}

	// Different events for one new thread, at once: still one thread.
	open2 := vendorOpened()
	open2.SourceRef = "vord_2"
	var wg2 sync.WaitGroup
	for v := int64(1); v <= 5; v++ {
		wg2.Add(1)
		go func(v int64) {
			defer wg2.Done()
			r.svc.HandleEvent(context.Background(), "vendor-service", envelope(t, "vendor-service", commcontract.EventThreadOpened, v, open2))
		}(v)
	}
	wg2.Wait()
	if n := r.scalar(t, `SELECT count(*) FROM comm_threads WHERE source_ref = 'vord_2'`); n != 1 {
		t.Fatalf("racing openings made %d threads", n)
	}
	if n := r.scalar(t, `SELECT last_source_version FROM comm_threads WHERE source_ref = 'vord_2'`); n != 5 {
		t.Fatalf("highest version applied = %d, want 5", n)
	}
}

func TestDBSyncClaimsNeverOverlapAndLateChangesStayDue(t *testing.T) {
	r := newDBRig(t)
	ctx := context.Background()
	for i := 0; i < 6; i++ {
		ev := vendorOpened()
		ev.SourceRef = "vord_c" + string(rune('a'+i))
		r.deliver(t, "vendor-service", commcontract.EventThreadOpened, 1, ev)
	}
	a, err := r.store.ClaimDue(ctx, r.pool, 4, time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	b, err := r.store.ClaimDue(ctx, r.pool, 4, time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	seen := map[string]bool{}
	for _, d := range append(a, b...) {
		if seen[d.ThreadID] {
			t.Fatalf("thread %s claimed twice", d.ThreadID)
		}
		seen[d.ThreadID] = true
	}
	if len(seen) != 6 {
		t.Fatalf("claimed %d of 6", len(seen))
	}

	// A change lands while generation 1 is being synced.
	d := a[0]
	var kind, ref string
	r.pool.QueryRow(ctx, `SELECT kind, source_ref FROM comm_threads WHERE id = $1`, d.ThreadID).Scan(&kind, &ref)
	ev := vendorOpened()
	ev.SourceRef = ref
	ev.Title = "Renamed"
	r.deliver(t, "vendor-service", commcontract.EventThreadOpened, 2, ev)
	if err := r.store.MarkSynced(ctx, r.pool, d.ThreadID, d.Generation); err != nil {
		t.Fatal(err)
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_threads WHERE id = $1 AND desired_generation > synced_generation`, d.ThreadID); n != 1 {
		t.Fatal("a change made during sync was marked synced")
	}
}

func TestDBSchemaGuards(t *testing.T) {
	r := newDBRig(t)
	ctx := context.Background()
	r.deliver(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	var threadID string
	r.pool.QueryRow(ctx, `SELECT id FROM comm_threads`).Scan(&threadID)

	r.store.EnsureIdentity(ctx, r.pool, commcontract.ActorVendorBranch, "br_2", "Other")
	if _, err := r.pool.Exec(ctx, `INSERT INTO comm_thread_members (thread_id, slot, actor_type, actor_id, display_name, state) VALUES ($1, 'vendor', 'vendor_branch', 'br_2', 'Other', 'ACTIVE')`, threadID); err == nil {
		t.Fatal("two active holders of one slot were allowed")
	}

	r.store.Log(ctx, r.pool, threadrepositories.Access{Caller: "x", Action: "SESSION_ISSUED", ActorType: "customer", ActorID: "c"})
	if _, err := r.pool.Exec(ctx, `UPDATE comm_access_log SET actor_id = 'someone-else'`); err == nil {
		t.Fatal("access log was edited")
	}
	if _, err := r.pool.Exec(ctx, `DELETE FROM comm_access_log`); err == nil {
		t.Fatal("access log was deleted")
	}

	if err := r.store.SetCFMeetUser(ctx, r.pool, commcontract.ActorVendorBranch, "br_2", "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"); err != nil {
		t.Fatal(err)
	}
	if err := r.store.SetCFMeetUser(ctx, r.pool, commcontract.ActorVendorBranch, "br_2", "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"); err == nil {
		t.Fatal("an identity was relinked to a different CF Meet user")
	}
}

func TestDBMigrationsRollBackCleanly(t *testing.T) {
	r := newDBRig(t)
	ctx := context.Background()
	// Newest first, every migration.
	for range 2 {
		if err := database.RollbackLastMigration(ctx, r.pool, "../../../../migrations"); err != nil {
			t.Fatal(err)
		}
	}
	if n := r.scalar(t, `SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public' AND table_name LIKE 'comm%'`); n != 1 {
		// Only the migrations tracking table may remain.
		t.Fatalf("%d tables left after rollback", n)
	}
	if err := database.ApplyMigrations(ctx, r.pool, "../../../../migrations"); err != nil {
		t.Fatalf("re-apply: %v", err)
	}
}

// Support on the real schema: find by reference, join (members synced),
// expiry and the audit trail, which nobody can rewrite.
func TestDBSupportJoinExpiryAndAudit(t *testing.T) {
	r := newDBRig(t)
	r.svc.support, r.svc.reader = r.store, &fakeReader{}
	r.deliver(t, "vendor-service", commcontract.EventThreadOpened, 1, vendorOpened())
	r.syncAll(t)
	ctx := context.Background()

	threads, err := r.svc.SupportThreads(ctx, backOffice, agent, "vord_1")
	if err != nil || len(threads) != 1 || !threads[0].Joinable || len(threads[0].Participants) != 2 {
		t.Fatalf("find: %+v %v", threads, err)
	}
	id := threads[0].ID
	if _, err := r.svc.SupportTranscript(ctx, backOffice, agent, id, 0, 50); err != nil {
		t.Fatal(err)
	}
	if _, err := r.svc.SupportJoin(ctx, backOffice, agent, id, 10*time.Minute); err != nil {
		t.Fatal(err)
	}
	// Joining again renews rather than duplicating.
	if _, err := r.svc.SupportJoin(ctx, backOffice, agent, id, 20*time.Minute); err != nil {
		t.Fatal(err)
	}
	if n := r.scalar(t, `SELECT count(*) FROM comm_support_members WHERE left_at IS NULL`); n != 1 {
		t.Fatalf("%d live joins", n)
	}
	r.syncAll(t)
	var conv string
	r.pool.QueryRow(ctx, `SELECT cfmeet_conversation_id::text FROM comm_threads WHERE id = $1`, id).Scan(&conv)
	agentUser := r.cf.users[commcontract.ExternalID(commcontract.ActorSupport, agent.ID)]
	if !r.cf.convs[conv].members[agentUser] {
		t.Fatal("support not added in CF Meet")
	}
	threads, _ = r.svc.SupportThreads(ctx, backOffice, agent, "vord_1")
	if len(threads[0].Support) != 1 || threads[0].Support[0].DisplayName != "Karryam Support · Ngozi" {
		t.Fatalf("presence: %+v", threads[0].Support)
	}

	r.now = r.now.Add(21 * time.Minute)
	if n, err := r.svc.SupportExpiryPass(ctx, 50); err != nil || n != 1 {
		t.Fatalf("expiry: %d %v", n, err)
	}
	r.syncAll(t)
	if r.cf.convs[conv].members[agentUser] {
		t.Fatal("support still in CF Meet after the join ran out")
	}
	for _, action := range []string{"SUPPORT_LOOKUP", "SUPPORT_READ", "SUPPORT_JOINED"} {
		if n := r.scalar(t, `SELECT count(*) FROM comm_access_log WHERE action = $1 AND actor_type = 'support_agent' AND detail->>'case' = 'case_42'`, action); n == 0 {
			t.Fatalf("%s not in the audit log", action)
		}
	}
	if _, err := r.pool.Exec(ctx, `DELETE FROM comm_access_log WHERE actor_type = 'support_agent'`); err == nil {
		t.Fatal("the audit log must be append-only")
	}
}
