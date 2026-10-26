package request

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

func TestPostgresFrequentCancellers(t *testing.T) {
	databaseURL := os.Getenv("DISPATCH_REQUEST_TEST_DATABASE_URL")
	if databaseURL == "" {
		databaseURL = os.Getenv("TEST_DATABASE_URL")
	}
	if databaseURL == "" {
		t.Skip("set DISPATCH_REQUEST_TEST_DATABASE_URL or TEST_DATABASE_URL to run request repository integration tests")
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	admin, err := pgxpool.New(ctx, databaseURL)
	if err != nil {
		t.Fatal(err)
	}
	defer admin.Close()
	schema := "request_penalty_test_" + strings.ReplaceAll(uuid.NewString(), "-", "")
	if _, err = admin.Exec(ctx, "CREATE SCHEMA "+schema); err != nil {
		t.Fatal(err)
	}
	defer admin.Exec(context.Background(), "DROP SCHEMA IF EXISTS "+schema+" CASCADE") //nolint:errcheck
	cfg, err := pgxpool.ParseConfig(databaseURL)
	if err != nil {
		t.Fatal(err)
	}
	cfg.ConnConfig.RuntimeParams["search_path"] = schema
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	// Only the columns the query reads; the real tables carry far more.
	if _, err = pool.Exec(ctx, `
		CREATE TABLE trips (id uuid PRIMARY KEY, provider_id uuid NOT NULL);
		CREATE TABLE cancellations (trip_id uuid NOT NULL, cancelled_by text NOT NULL, cancelled_at timestamptz NOT NULL)`); err != nil {
		t.Fatal(err)
	}

	now := time.Now().UTC()
	frequent, occasional, customerCancelled, stale := uuid.NewString(), uuid.NewString(), uuid.NewString(), uuid.NewString()
	cancelTrip := func(provider, by string, at time.Time) {
		trip := uuid.NewString()
		if _, err := pool.Exec(ctx, `INSERT INTO trips(id,provider_id) VALUES($1,$2)`, trip, provider); err != nil {
			t.Fatal(err)
		}
		if _, err := pool.Exec(ctx, `INSERT INTO cancellations(trip_id,cancelled_by,cancelled_at) VALUES($1,$2,$3)`, trip, by, at); err != nil {
			t.Fatal(err)
		}
	}
	for i := 0; i < 3; i++ {
		cancelTrip(frequent, "provider", now.Add(-time.Duration(i)*time.Hour))
		cancelTrip(customerCancelled, "customer", now)
		cancelTrip(stale, "provider", now.Add(-10*24*time.Hour))
	}
	cancelTrip(occasional, "provider", now)

	got, err := (&PostgresRepository{db: pool}).FrequentCancellers(ctx,
		[]string{frequent, occasional, customerCancelled, stale}, now.Add(-7*24*time.Hour), 3)
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 || got[0] != frequent {
		t.Fatalf("frequent cancellers = %v, want only %s", got, frequent)
	}
}
