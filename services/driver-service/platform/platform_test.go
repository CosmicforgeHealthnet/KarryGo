package platform

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/events"
	"cosmicforge/logistics/shared/go/outbox"
)

const migrationsDir = "migrations"

// ---------------------------------------------------------------------------
// Without a database
// ---------------------------------------------------------------------------

func TestTarget(t *testing.T) {
	read := func(dsn string) (string, string, error) {
		db, schema, ok := strings.Cut(dsn, "#")
		if !ok {
			return "", "", fmt.Errorf("bad")
		}
		return db, schema, nil
	}
	ok := map[string]string{"taxi": "one#taxi", "dispatch": "one#dispatch", "hauling": "one#hauling"}
	if got, err := Target(ok, read); err != nil || got != "one#taxi" {
		t.Fatalf("shared database: got %q, %v", got, err)
	}
	for name, dsns := range map[string]map[string]string{
		"missing mode":      {"taxi": "one#taxi", "dispatch": "one#dispatch"},
		"two databases":     {"taxi": "one#taxi", "dispatch": "two#dispatch", "hauling": "one#hauling"},
		"wrong schema":      {"taxi": "one#taxi", "dispatch": "one#public", "hauling": "one#hauling"},
		"unreadable string": {"taxi": "one#taxi", "dispatch": "one", "hauling": "one#hauling"},
	} {
		if _, err := Target(dsns, read); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

// TestPlatformTablesMatchMigrations keeps Tables in step with the migrations.
func TestPlatformTablesMatchMigrations(t *testing.T) {
	var created []string
	files, err := migrationFiles(migrationsDir)
	if err != nil {
		t.Fatal(err)
	}
	re := regexp.MustCompile(`(?m)^CREATE TABLE platform\.(\w+)`)
	for _, f := range files {
		body, err := os.ReadFile(filepath.Join(migrationsDir, f))
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range re.FindAllStringSubmatch(string(body), -1) {
			created = append(created, m[1])
		}
	}
	var want []string
	for table := range Tables {
		want = append(want, table)
	}
	sort.Strings(created)
	sort.Strings(want)
	if strings.Join(created, ",") != strings.Join(want, ",") {
		t.Fatalf("migrations create %v, Tables lists %v", created, want)
	}
}

// modeMigrationsTouchingPlatformTables are the mode migration files that
// create or change a table now owned by platform. They ran before the move.
// A new file touching one of those tables would find a view and fail: the
// change belongs in platform/migrations instead.
var modeMigrationsTouchingPlatformTables = []string{
	"dispatch/migrations/000060_customer_movement_outbox.up.sql",
	"dispatch/migrations/000065_customer_movement_reconcile_index.up.sql",
	"dispatch/migrations/000068_referral_outbox.up.sql",
	"dispatch/migrations/000084_verification_intake.up.sql",
	"dispatch/migrations/000087_verification_notices.up.sql",
	"hauling/migrations/020_customer_movement_outbox.up.sql",
	"hauling/migrations/025_customer_movement_reconcile_index.up.sql",
	"hauling/migrations/027_referral_outbox.up.sql",
	"hauling/migrations/041_verification_intake.up.sql",
	"hauling/migrations/043_verification_notices.up.sql",
	"taxi/migrations/022_referral_outbox.sql",
	"taxi/migrations/036_verification_intake.up.sql",
	"taxi/migrations/039_verification_notices.up.sql",
}

func TestModeMigrationsLeavePlatformTablesAlone(t *testing.T) {
	var tables []string
	for table := range Tables {
		tables = append(tables, regexp.QuoteMeta(table))
	}
	re := regexp.MustCompile(`\b(` + strings.Join(tables, "|") + `)\b`)
	var found []string
	for _, mode := range Modes {
		dir := filepath.Join("..", mode, "migrations")
		entries, err := os.ReadDir(dir)
		if err != nil {
			t.Fatal(err)
		}
		for _, e := range entries {
			if e.IsDir() || !strings.HasSuffix(e.Name(), ".sql") || strings.HasSuffix(e.Name(), ".down.sql") {
				continue
			}
			body, err := os.ReadFile(filepath.Join(dir, e.Name()))
			if err != nil {
				t.Fatal(err)
			}
			if re.Match(body) {
				found = append(found, mode+"/migrations/"+e.Name())
			}
		}
	}
	sort.Strings(found)
	known := map[string]bool{}
	for _, f := range modeMigrationsTouchingPlatformTables {
		known[f] = true
	}
	for _, f := range found {
		if !known[f] {
			t.Errorf("%s touches a table that lives in schema platform; put the change in platform/migrations", f)
		}
	}
	for _, f := range modeMigrationsTouchingPlatformTables {
		if !contains(found, f) {
			t.Errorf("%s is listed but no longer touches a platform table; update the list", f)
		}
	}
}

func contains(list []string, s string) bool {
	for _, v := range list {
		if v == s {
			return true
		}
	}
	return false
}

// ---------------------------------------------------------------------------
// Against a real database
// ---------------------------------------------------------------------------

// combined is a fresh database with every mode migrated into its own schema,
// exactly as driver-service's combined database is.
type combined struct {
	admin string
	name  string
	url   string
	pools map[string]*pgxpool.Pool // one per mode, search_path=<mode>,public
	db    *pgxpool.Pool            // no search_path: every name qualified
}

func newCombined(t *testing.T) *combined {
	t.Helper()
	base := os.Getenv("DRIVER_TEST_DATABASE_URL")
	if base == "" {
		t.Skip("DRIVER_TEST_DATABASE_URL is not set")
	}
	ctx := context.Background()
	suffix := make([]byte, 4)
	_, _ = rand.Read(suffix)
	c := &combined{admin: base, name: "driver_platform_test_" + hex.EncodeToString(suffix), pools: map[string]*pgxpool.Pool{}}

	admin, err := pgx.Connect(ctx, base)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := admin.Exec(ctx, `CREATE DATABASE `+c.name); err != nil {
		t.Fatal(err)
	}
	_ = admin.Close(ctx)
	t.Cleanup(func() {
		for _, p := range c.pools {
			p.Close()
		}
		if c.db != nil {
			c.db.Close()
		}
		admin, err := pgx.Connect(context.Background(), base)
		if err != nil {
			t.Errorf("drop %s: %v", c.name, err)
			return
		}
		defer admin.Close(context.Background())
		if _, err := admin.Exec(context.Background(), `DROP DATABASE `+c.name+` WITH (FORCE)`); err != nil {
			t.Errorf("drop %s: %v", c.name, err)
		}
	})

	u, err := url.Parse(base)
	if err != nil {
		t.Fatal(err)
	}
	u.Path = "/" + c.name
	q := u.Query()
	q.Del("options")
	q.Del("search_path")
	u.RawQuery = q.Encode()
	c.url = u.String()
	c.db = mustPool(t, c.url)
	if _, err := c.db.Exec(ctx, `CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public; CREATE SCHEMA taxi; CREATE SCHEMA dispatch; CREATE SCHEMA hauling`); err != nil {
		t.Fatal(err)
	}
	for _, mode := range Modes {
		mq := u.Query()
		mq.Set("options", "-c search_path="+mode+",public")
		mu := *u
		mu.RawQuery = mq.Encode()
		c.pools[mode] = mustPool(t, mu.String())
		applyModeMigrations(t, c.pools[mode], mode)
	}
	return c
}

func mustPool(t *testing.T, dsn string) *pgxpool.Pool {
	t.Helper()
	p, err := pgxpool.New(context.Background(), dsn)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

// applyModeMigrations applies a mode's migration files the way its own runner
// selects them: taxi and hauling every *.sql but *.down.sql, dispatch its
// golang-migrate *.up.sql files.
func applyModeMigrations(t *testing.T, db *pgxpool.Pool, mode string) {
	t.Helper()
	dir := filepath.Join("..", mode, "migrations")
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, e := range entries {
		n := e.Name()
		switch {
		case e.IsDir(), !strings.HasSuffix(n, ".sql"), strings.HasSuffix(n, ".down.sql"):
		case mode == "dispatch" && !strings.HasSuffix(n, ".up.sql"):
		default:
			names = append(names, n)
		}
	}
	sort.Strings(names)
	for _, n := range names {
		body, err := os.ReadFile(filepath.Join(dir, n))
		if err != nil {
			t.Fatal(err)
		}
		if _, err := db.Exec(context.Background(), string(body)); err != nil {
			t.Fatalf("%s/%s: %v", mode, n, err)
		}
	}
}

func (c *combined) exec(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) {
	t.Helper()
	if _, err := pool.Exec(context.Background(), sql, args...); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
}

func (c *combined) count(t *testing.T, pool *pgxpool.Pool, sql string, args ...any) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(), sql, args...).Scan(&n); err != nil {
		t.Fatalf("%s: %v", sql, err)
	}
	return n
}

// seed writes rows into every mode's own tables before the move, with keys
// that repeat across modes, which the platform tables must keep apart.
func (c *combined) seed(t *testing.T) {
	for _, mode := range Modes {
		p := c.pools[mode]
		c.exec(t, p, `INSERT INTO referral_outbox(id,event_type,schema_version,aggregate_type,aggregate_id,payload,status)
			VALUES('evt-shared','identity.provider.registered.v1',1,'provider',$1,'{}','PUBLISHED'),($1||'-pending','identity.provider.registered.v1',1,'provider',$1,'{}','PENDING')`, mode)
		c.exec(t, p, `INSERT INTO verification_decision_inbox(event_id,case_id,subject_type,subject_id,decision,source_version,outcome)
			VALUES('decision-shared','case-'||$1,'SUBJECT_'||upper($1),'subject-'||$1,'APPROVE',1,'APPLIED')`, mode)
		c.exec(t, p, `INSERT INTO verification_notice_outbox(event_id,provider_id,subject_type,decision) VALUES('decision-shared','provider-'||$1,'SUBJECT_'||upper($1),'APPROVE')`, mode)
		c.exec(t, p, `INSERT INTO verification_intake_outbox(idempotency_key,subject_type,subject_id,submission_ref,payload) VALUES('intake-shared','PROVIDER','subject-shared','sub-1','{}')`)
		c.exec(t, p, `INSERT INTO verification_subject_decisions(subject_type,subject_id,case_id,source_version,decision,status,decided_at)
			VALUES('SUBJECT_'||upper($1),'subject-'||$1,'case-'||$1,1,'APPROVE','ACTIVE',now())`, mode)
	}
	for _, mode := range []string{"dispatch", "hauling"} {
		p := c.pools[mode]
		c.exec(t, p, `INSERT INTO customer_movement_emissions(authority,source_ref,state,fingerprint,source_version) VALUES(upper($1),'job-1','ASSIGNED','fp',1)`, mode)
		// Both modes start their own sequence at 1: the ids collide.
		c.exec(t, p, `INSERT INTO customer_movement_outbox(event_id,authority,source_ref,source_version,payload) VALUES($1||'-1',upper($1),'job-1',1,'{}'),($1||'-2',upper($1),'job-1',2,'{}')`, mode)
	}
}

func (c *combined) apply(t *testing.T) {
	t.Helper()
	if err := Apply(context.Background(), c.db, migrationsDir); err != nil {
		t.Fatal(err)
	}
}

func TestPlatformMigration_MovesRowsAndKeepsModesApart(t *testing.T) {
	c := newCombined(t)
	c.seed(t)
	c.apply(t)

	for table, modes := range Tables {
		if got, want := c.count(t, c.db, `SELECT count(*) FROM platform.`+table), 0; got == want {
			t.Errorf("platform.%s is empty after the move", table)
		}
		for _, mode := range modes {
			var kind string
			if err := c.db.QueryRow(context.Background(), `SELECT relkind::text FROM pg_class WHERE oid = to_regclass($1)`, mode+"."+table).Scan(&kind); err != nil || kind != "v" {
				t.Errorf("%s.%s: relkind %q, %v; want a view", mode, table, kind, err)
			}
			viewRows := c.count(t, c.pools[mode], `SELECT count(*) FROM `+table)
			oldRows := c.count(t, c.db, fmt.Sprintf(`SELECT count(*) FROM %s.%s__premerge`, mode, table))
			platformRows := c.count(t, c.db, `SELECT count(*) FROM platform.`+table+` WHERE service_line = $1`, mode)
			if viewRows != oldRows || platformRows != oldRows || oldRows == 0 {
				t.Errorf("%s.%s: view %d, platform %d, old table %d rows", mode, table, viewRows, platformRows, oldRows)
			}
		}
	}

	// The shared keys did not collide: each mode still has its own.
	if got := c.count(t, c.db, `SELECT count(*) FROM platform.referral_outbox WHERE id = 'evt-shared'`); got != 3 {
		t.Errorf("referral evt-shared: %d rows, want one per mode", got)
	}
	if got := c.count(t, c.db, `SELECT count(DISTINCT id) FROM platform.customer_movement_outbox`); got != 4 {
		t.Errorf("movement outbox ids: %d distinct, want 4", got)
	}
	// Ids were reissued in each mode's old order.
	var first, second string
	if err := c.pools["hauling"].QueryRow(context.Background(), `SELECT string_agg(event_id, ',' ORDER BY id), '' FROM customer_movement_outbox`).Scan(&first, &second); err != nil || first != "hauling-1,hauling-2" {
		t.Errorf("hauling movement order: %q, %v", first, err)
	}

	// Writes to a moved table are refused, so nothing can land where the
	// platform table never sees it.
	if _, err := c.db.Exec(context.Background(), `UPDATE taxi.referral_outbox__premerge SET attempts = 1`); err == nil || !strings.Contains(err.Error(), "moved to platform") {
		t.Errorf("write to moved table: %v", err)
	}
	// A mode cannot write another mode's rows.
	if _, err := c.pools["taxi"].Exec(context.Background(), `INSERT INTO referral_outbox(id,event_type,schema_version,aggregate_type,aggregate_id,payload,service_line) VALUES('x','e',1,'a','b','{}','dispatch')`); err == nil {
		t.Error("taxi wrote a dispatch row")
	}
	if got := c.count(t, c.pools["taxi"], `SELECT count(*) FROM referral_outbox WHERE aggregate_id <> 'taxi'`); got != 0 {
		t.Errorf("taxi sees %d rows of other modes", got)
	}

	// Running again changes nothing.
	before := c.count(t, c.db, `SELECT count(*) FROM platform.referral_outbox`)
	c.apply(t)
	if after := c.count(t, c.db, `SELECT count(*) FROM platform.referral_outbox`); after != before {
		t.Errorf("re-run: %d rows, was %d", after, before)
	}
}

// TestPlatformMigration_ViewsMatchTheModeTables is the drift check: each view
// shows exactly the columns of the table it replaced, with the same types, and
// the platform table keeps each column's nullability and default.
func TestPlatformMigration_ViewsMatchTheModeTables(t *testing.T) {
	c := newCombined(t)
	c.apply(t)
	ctx := context.Background()
	type column struct{ name, typ, nullable, def string }
	columns := func(schema, table string) []column {
		rows, err := c.db.Query(ctx, `SELECT a.attname, format_type(a.atttypid, a.atttypmod), CASE WHEN a.attnotnull THEN 'NOT NULL' ELSE '' END, COALESCE(pg_get_expr(d.adbin, d.adrelid), '')
			FROM pg_attribute a LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
			WHERE a.attrelid = to_regclass($1) AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum`, schema+"."+table)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		var out []column
		for rows.Next() {
			var col column
			if err := rows.Scan(&col.name, &col.typ, &col.nullable, &col.def); err != nil {
				t.Fatal(err)
			}
			out = append(out, col)
		}
		return out
	}
	for table, modes := range Tables {
		base := columns("platform", table)
		if len(base) == 0 || base[len(base)-1].name != "service_line" {
			t.Fatalf("platform.%s: service_line is not the last column", table)
		}
		for _, mode := range modes {
			old := columns(mode, table+"__premerge")
			view := columns(mode, table)
			if len(view) != len(old)+1 || len(base) != len(old)+1 {
				t.Errorf("%s.%s: view has %d columns, platform %d, old table %d", mode, table, len(view), len(base), len(old))
				continue
			}
			for i, o := range old {
				if view[i].name != o.name || view[i].typ != o.typ {
					t.Errorf("%s.%s column %d: view %s %s, old %s %s", mode, table, i, view[i].name, view[i].typ, o.name, o.typ)
				}
				b := base[i]
				oldDef, baseDef := o.def, b.def
				if strings.HasPrefix(oldDef, "nextval(") && strings.HasPrefix(baseDef, "nextval(") {
					oldDef, baseDef = "nextval", "nextval" // one sequence for all modes
				}
				if b.name != o.name || b.typ != o.typ || b.nullable != o.nullable || baseDef != oldDef {
					t.Errorf("%s.%s column %s: platform %+v, old %+v", mode, table, o.name, b, o)
				}
			}
			if got := view[len(view)-1]; got.name != "service_line" || got.def != "'"+mode+"'::text" {
				t.Errorf("%s.%s: service_line column %+v, want default '%s'", mode, table, got, mode)
			}
		}
	}

	// Every unique key of the old tables is still enforced: either as it was
	// (where code names it in ON CONFLICT) or with service_line in front.
	uniqueKeys := func(schema, table string) map[string]bool {
		rows, err := c.db.Query(ctx, `SELECT string_agg(a.attname, ',' ORDER BY k.ord) FROM pg_index i
			CROSS JOIN LATERAL unnest(i.indkey) WITH ORDINALITY AS k(attnum, ord)
			JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = k.attnum
			WHERE i.indrelid = to_regclass($1) AND i.indisunique AND i.indpred IS NULL GROUP BY i.indexrelid`, schema+"."+table)
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		out := map[string]bool{}
		for rows.Next() {
			var cols string
			if err := rows.Scan(&cols); err != nil {
				t.Fatal(err)
			}
			out[cols] = true
		}
		return out
	}
	for table, modes := range Tables {
		platformKeys := uniqueKeys("platform", table)
		for key := range uniqueKeys(modes[0], table+"__premerge") {
			if !platformKeys[key] && !platformKeys["service_line,"+key] {
				t.Errorf("platform.%s lost the unique key (%s); has %v", table, key, platformKeys)
			}
		}
	}
}

// TestPlatformMigration_SharedCodeWorksThroughTheViews runs the shared
// packages' own code against the views.
func TestPlatformMigration_SharedCodeWorksThroughTheViews(t *testing.T) {
	c := newCombined(t)
	c.apply(t)
	ctx := context.Background()

	// shared/go/outbox: append, claim with SKIP LOCKED, publish.
	for _, mode := range Modes {
		store, err := outbox.NewStore(c.pools[mode], "referral_outbox")
		if err != nil {
			t.Fatal(err)
		}
		env, err := outbox.NewEnvelope("driver-service", "identity.provider.registered.v1", "provider", "p-"+mode, 1, map[string]string{"mode": mode})
		if err != nil {
			t.Fatal(err)
		}
		if err := store.Append(ctx, c.pools[mode], env); err != nil {
			t.Fatalf("%s append: %v", mode, err)
		}
		records, err := store.ClaimBatch(ctx, "test-"+mode, time.Minute, 10, nil)
		if err != nil || len(records) != 1 || records[0].ID != env.EventID {
			t.Fatalf("%s claim: %v, %v", mode, records, err)
		}
		if err := store.MarkPublished(ctx, "test-"+mode, env.EventID); err != nil {
			t.Fatalf("%s publish: %v", mode, err)
		}
	}
	if got := c.count(t, c.db, `SELECT count(*) FROM platform.referral_outbox WHERE status = 'PUBLISHED'`); got != 3 {
		t.Errorf("published across modes: %d, want 3", got)
	}

	// shared/go/events: the emitter's ON CONFLICT (authority, source_ref)
	// upsert and its outbox insert.
	for _, mode := range []string{"dispatch", "hauling"} {
		authority, kind := events.MovementAuthorityDispatch, events.MovementTypeDispatch
		if mode == "hauling" {
			authority, kind = events.MovementAuthorityHauling, events.MovementTypeHaulage
		}
		emitter := &events.Emitter{Pool: c.pools[mode], SourceService: "driver-service", EntityType: "booking"}
		for _, state := range []string{events.MovementStateSearching, events.MovementStateAssigned} {
			if _, err := emitter.Emit(ctx, []events.MovementSummary{{CustomerID: "c-1", Authority: authority, SourceRef: "job-1", MovementType: kind, State: state}}); err != nil {
				t.Fatalf("%s emit %s: %v", mode, state, err)
			}
		}
		if got := c.count(t, c.pools[mode], `SELECT count(*) FROM customer_movement_outbox`); got != 2 {
			t.Errorf("%s movement outbox: %d rows, want 2", mode, got)
		}
		if got := c.count(t, c.pools[mode], `SELECT source_version FROM customer_movement_emissions WHERE source_ref = 'job-1'`); got != 2 {
			t.Errorf("%s emission version: %d, want 2", mode, got)
		}
	}

	// shared/go/verificationintake's inbox: ON CONFLICT DO NOTHING reports a
	// duplicate within a mode, never across modes.
	insert := func(mode string) int64 {
		tag, err := c.pools[mode].Exec(ctx, `INSERT INTO verification_decision_inbox(event_id,case_id,subject_type,subject_id,decision,source_version,outcome)
			VALUES('evt-1','case','T','s',$1,1,'RECEIVING') ON CONFLICT DO NOTHING`, "APPROVE")
		if err != nil {
			t.Fatal(err)
		}
		return tag.RowsAffected()
	}
	if insert("taxi") != 1 || insert("dispatch") != 1 || insert("taxi") != 0 {
		t.Error("decision inbox duplicates are not kept per mode")
	}
}

// TestPlatformMigration_Undo gives every mode its own tables back with every
// row, including rows written and changes made after the move.
func TestPlatformMigration_Undo(t *testing.T) {
	c := newCombined(t)
	c.seed(t)
	c.apply(t)
	ctx := context.Background()

	c.exec(t, c.pools["taxi"], `UPDATE referral_outbox SET status = 'PUBLISHED' WHERE id = 'taxi-pending'`)
	c.exec(t, c.pools["dispatch"], `INSERT INTO referral_outbox(id,event_type,schema_version,aggregate_type,aggregate_id,payload) VALUES('after','e',1,'a','dispatch','{}')`)
	c.exec(t, c.pools["hauling"], `INSERT INTO customer_movement_outbox(event_id,authority,source_ref,source_version,payload) VALUES('hauling-3','HAULING','job-1',3,'{}')`)

	down, err := os.ReadFile(filepath.Join(migrationsDir, "001_shared_outboxes.down.sql"))
	if err != nil {
		t.Fatal(err)
	}
	if err := pgx.BeginFunc(ctx, c.db, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, string(down)); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `DELETE FROM `+Tracker+` WHERE name = '001_shared_outboxes.sql'`)
		return err
	}); err != nil {
		t.Fatalf("undo: %v", err)
	}

	for table, modes := range Tables {
		if c.count(t, c.db, `SELECT count(*) FROM pg_class WHERE oid = to_regclass($1)`, "platform."+table) != 0 {
			t.Errorf("platform.%s still exists", table)
		}
		for _, mode := range modes {
			var kind string
			if err := c.db.QueryRow(ctx, `SELECT relkind::text FROM pg_class WHERE oid = to_regclass($1)`, mode+"."+table).Scan(&kind); err != nil || kind != "r" {
				t.Errorf("%s.%s: relkind %q, %v; want its table back", mode, table, kind, err)
			}
		}
	}
	if got := c.count(t, c.pools["taxi"], `SELECT count(*) FROM referral_outbox WHERE status = 'PUBLISHED'`); got != 2 {
		t.Errorf("taxi published rows after undo: %d, want 2 (the change made after the move kept)", got)
	}
	if got := c.count(t, c.pools["dispatch"], `SELECT count(*) FROM referral_outbox WHERE id = 'after'`); got != 1 {
		t.Error("row written after the move was lost")
	}
	if got := c.count(t, c.pools["hauling"], `SELECT count(*) FROM customer_movement_outbox`); got != 3 {
		t.Errorf("hauling movement rows after undo: %d, want 3", got)
	}
	// The sequence moved past the ids it got back.
	c.exec(t, c.pools["hauling"], `INSERT INTO customer_movement_outbox(event_id,authority,source_ref,source_version,payload) VALUES('hauling-4','HAULING','job-1',4,'{}')`)
	if got := c.count(t, c.pools["dispatch"], `SELECT count(*) FROM verification_notice_outbox`); got != 1 {
		t.Errorf("dispatch notices after undo: %d, want 1", got)
	}

	// And the move can be made again.
	c.apply(t)
	if got := c.count(t, c.db, `SELECT count(*) FROM platform.customer_movement_outbox WHERE service_line = 'hauling'`); got != 4 {
		t.Errorf("hauling movement rows after moving again: %d, want 4", got)
	}
}
