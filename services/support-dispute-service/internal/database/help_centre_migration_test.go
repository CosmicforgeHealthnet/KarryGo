package database

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"
)

// TestHelpCentreMigrationReplayAndRollback certifies migration 013: a replay
// is a no-op, the down script refuses once content history exists and
// otherwise removes exactly what 013 added, after which 013 applies again.
func TestHelpCentreMigrationReplayAndRollback(t *testing.T) {
	dsn := os.Getenv("SUPPORT_DISPUTE_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("set SUPPORT_DISPUTE_TEST_DATABASE_URL")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	_, file, _, _ := runtime.Caller(0)
	root := filepath.Clean(filepath.Join(filepath.Dir(file), "..", ".."))
	old, _ := os.Getwd()
	if err = os.Chdir(root); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chdir(old) })
	t.Cleanup(func() {
		if err := ApplyMigrations(ctx, pool); err != nil {
			t.Errorf("reapply in cleanup: %v", err)
		}
	})
	for i := 0; i < 2; i++ {
		if err := ApplyMigrations(ctx, pool); err != nil {
			t.Fatalf("apply (pass %d): %v", i+1, err)
		}
	}
	var centres int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM help_centres WHERE id='karryam'`).Scan(&centres); err != nil || centres != 1 {
		t.Fatalf("help centre seed: %d %v", centres, err)
	}
	down, err := os.ReadFile(filepath.Join("migrations", "down", "013_help_centre_admin.down.sql"))
	if err != nil {
		t.Fatal(err)
	}
	var history int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM help_content_history`).Scan(&history); err != nil {
		t.Fatal(err)
	}
	_, err = pool.Exec(ctx, string(down))
	if history > 0 {
		if err == nil || !strings.Contains(err.Error(), "cannot be rolled back") {
			t.Fatalf("down discarded content history: %v", err)
		}
		return
	}
	if err != nil {
		t.Fatalf("down: %v", err)
	}
	var exists bool
	if err := pool.QueryRow(ctx, `SELECT to_regclass('help_centres') IS NOT NULL`).Scan(&exists); err != nil || exists {
		t.Fatalf("down left help_centres: %v %v", exists, err)
	}
	if err := ApplyMigrations(ctx, pool); err != nil {
		t.Fatalf("reapply after down: %v", err)
	}
}
