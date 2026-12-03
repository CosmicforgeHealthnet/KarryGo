package integration_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"

	platformobs "cosmicforge/logistics/shared/go/observability"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tracing"
)

// TestSection65_DurableGaugeQueriesRunAgainstRealSchema proves every
// database-derived gauge family's SQL is valid against the migrated schema
// and that the outbox family breakdown reflects real rows.
func TestSection65_DurableGaugeQueriesRunAgainstRealSchema(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "Observability Co", "RC-OBS-65")

	repo := events.NewOutboxRepository(pool)
	for _, eventType := range []string{"organization.assignment.accepted.v1", "organization.assignment.expired.v1", "organization.member.added.v1"} {
		envelope, err := events.NewEnvelope(eventType, 1, "test_aggregate", "agg_1", 1, org.ID, "cor_1", map[string]any{"k": "v"}, false)
		if err != nil {
			t.Fatal(err)
		}
		if err := repo.Append(ctx, pool, envelope); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_jobs (id, job_type, status, scheduled_at) VALUES
		('job_obs_1', 'obs.test', 'PENDING', now() - interval '5 minutes'),
		('job_obs_2', 'obs.test', 'RUNNING', now())`); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_jobs SET lease_owner = 'w', lease_expires_at = now() - interval '1 minute' WHERE id = 'job_obs_2'`); err != nil {
		t.Fatal(err)
	}

	metrics := observability.NewMetrics()
	if err := observability.CollectDurableGauges(ctx, metrics, platformobs.PoolQuerier(pool)); err != nil {
		t.Fatalf("a durable gauge family failed against the real schema: %v", err)
	}
	if got := metrics.GaugeValue("fleet_partner_outbox_pending_by_family", map[string]string{"event_family": "organization.assignment"}); got != 2 {
		t.Fatalf("organization.assignment pending = %v, want 2", got)
	}
	if got := metrics.GaugeValue("fleet_partner_jobs_by_type", map[string]string{"job_type": "obs.test", "status": "PENDING"}); got != 1 {
		t.Fatalf("jobs by type = %v", got)
	}
	if got := metrics.GaugeValue("fleet_partner_jobs_expired_leases", map[string]string{"job_type": "obs.test"}); got != 1 {
		t.Fatalf("expired leases = %v", got)
	}
	if got := metrics.GaugeValue("fleet_partner_jobs_oldest_due_age_seconds", map[string]string{"job_type": "obs.test"}); got < 290 {
		t.Fatalf("oldest due age = %v", got)
	}
	rendered := metrics.Render()
	if strings.Contains(rendered, org.ID) {
		t.Fatal("a durable gauge leaked an organization id into a label")
	}
}

// TestSection65_InboxDeliveriesCounted proves duplicate and mismatched
// deliveries are counted per consumer on the real inbox path.
func TestSection65_InboxDeliveriesCounted(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	metrics := observability.NewMetrics()
	events.SetInboxMetrics(metrics)
	t.Cleanup(func() { events.SetInboxMetrics(nil) })
	inbox := events.NewInboxRepository(pool)

	deliver := func(payload string) error {
		return database.WithinTx(ctx, pool, func(tx pgx.Tx) error {
			if err := inbox.Begin(ctx, tx, "obs-consumer", "evt_obs_1", "x.y.z.v1", 1, []byte(payload)); err != nil {
				return err
			}
			return inbox.MarkProcessed(ctx, tx, "obs-consumer", "evt_obs_1")
		})
	}
	if err := deliver(`{"a":1}`); err != nil {
		t.Fatal(err)
	}
	if err := deliver(`{"a":1}`); !errors.Is(err, events.ErrDuplicateEvent) {
		t.Fatalf("second delivery err = %v", err)
	}
	if err := deliver(`{"a":2}`); !errors.Is(err, events.ErrPayloadMismatch) {
		t.Fatalf("mismatch err = %v", err)
	}
	for result, want := range map[string]float64{"accepted": 1, "duplicate": 1, "payload_mismatch": 1} {
		if got := metrics.CounterValue("fleet_partner_inbox_deliveries_total", map[string]string{"consumer": "obs-consumer", "result": result}); got != want {
			t.Errorf("%s = %v, want %v", result, got, want)
		}
	}
}

// TestSection65_PoolTracerRecordsQueryDuration proves the pgx query tracer
// installed through database.PoolOptions observes real queries.
func TestSection65_PoolTracerRecordsQueryDuration(t *testing.T) {
	base := testPool(t)
	metrics := observability.NewMetrics()
	pool, err := database.NewPool(context.Background(), base.Config().ConnString(), database.PoolOptions{
		MaxConns: 2, Tracer: tracing.NewDBTracer(metrics, config.ServiceName, "test"),
	})
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	var one int
	if err := pool.QueryRow(context.Background(), `SELECT 1`).Scan(&one); err != nil {
		t.Fatal(err)
	}
	if metrics.DurationCount("fleet_partner_db_query_duration", map[string]string{"operation": "select"}) == 0 {
		t.Fatal("query duration not recorded by the pool tracer")
	}
	if !strings.Contains(metrics.Render(), `fleet_partner_db_query_duration_seconds_bucket{operation="select",le="0.001"}`) {
		t.Fatal("query duration must render as a histogram")
	}
}

// TestSection65_VersionReportsSchemaVersion proves GET /version reports the
// highest applied migration from the real tracking table.
func TestSection65_VersionReportsSchemaVersion(t *testing.T) {
	pool := testPool(t)
	router := app.BuildRouter(app.Options{
		Config:  config.Config{AppEnv: "test", MaxRequestBodyBytes: 1 << 20},
		Metrics: observability.NewMetrics(),
		Build:   app.BuildInfo{Version: "1.2.3", Commit: "abc123", BuildTime: "2026-12-03T00:00:00Z", Environment: "test"},
		SchemaVersion: func(ctx context.Context) (string, error) {
			return database.CurrentSchemaVersion(ctx, pool)
		},
	})
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/version", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d", rec.Code)
	}
	var body map[string]string
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	var want string
	if err := pool.QueryRow(context.Background(), `SELECT max(version) FROM fleet_partner_schema_migrations`).Scan(&want); err != nil {
		t.Fatal(err)
	}
	if body["schemaVersion"] != want || body["version"] != "1.2.3" || body["commit"] != "abc123" || body["service"] != config.ServiceName {
		t.Fatalf("body = %v, want schema %s", body, want)
	}
}
