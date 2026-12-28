// Package platform owns the tables the driver modes share in the combined
// database: one table per family in schema "platform", with a service_line
// column, where each mode used to keep its own copy.
//
// The modes' code does not change. In each mode schema the old table name
// becomes a view showing only that mode's rows (see migrations/001_*.sql), so
// a mode reads and writes exactly what it did before.
//
// The platform migrations run once the modes' own migrations have created
// their tables, and only when all three modes share one database, one schema
// each. A mode running on a database of its own keeps its own tables.
package platform

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Modes are the schemas whose shared tables move into platform.
var Modes = []string{"taxi", "dispatch", "hauling"}

// Tables are the tables that live in platform, with the modes that had a copy.
// Kept in step with migrations/ by TestPlatformTablesMatchMigrations.
var Tables = map[string][]string{
	"referral_outbox":                {"taxi", "dispatch", "hauling"},
	"verification_decision_inbox":    {"taxi", "dispatch", "hauling"},
	"verification_notice_outbox":     {"taxi", "dispatch", "hauling"},
	"verification_intake_outbox":     {"taxi", "dispatch", "hauling"},
	"verification_subject_decisions": {"taxi", "dispatch", "hauling"},
	"customer_movement_emissions":    {"dispatch", "hauling"},
	"customer_movement_outbox":       {"dispatch", "hauling"},
}

// Tracker records which platform migrations are applied. The bootstrap script
// uses the same table, so the two agree.
const Tracker = "platform.platform_schema_migrations"

// Apply applies every dir/*.sql file (not *.down.sql) in name order, each in
// its own transaction together with its row in the tracker, so a failing file
// leaves nothing behind and a re-run skips what is applied.
func Apply(ctx context.Context, db *pgxpool.Pool, dir string) error {
	if _, err := db.Exec(ctx, `CREATE SCHEMA IF NOT EXISTS platform`); err != nil {
		return fmt.Errorf("create schema platform: %w", err)
	}
	if _, err := db.Exec(ctx, `CREATE TABLE IF NOT EXISTS `+Tracker+` (name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())`); err != nil {
		return fmt.Errorf("create platform migration tracker: %w", err)
	}
	names, err := migrationFiles(dir)
	if err != nil {
		return err
	}
	for _, name := range names {
		var applied bool
		if err := db.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM `+Tracker+` WHERE name = $1)`, name).Scan(&applied); err != nil {
			return fmt.Errorf("read platform migration tracker for %s: %w", name, err)
		}
		if applied {
			continue
		}
		body, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			return err
		}
		if err := pgx.BeginFunc(ctx, db, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, string(body)); err != nil {
				return fmt.Errorf("apply platform migration %s: %w", name, err)
			}
			if _, err := tx.Exec(ctx, `INSERT INTO `+Tracker+` (name) VALUES ($1)`, name); err != nil {
				return fmt.Errorf("record platform migration %s: %w", name, err)
			}
			return nil
		}); err != nil {
			return err
		}
	}
	return nil
}

func migrationFiles(dir string) ([]string, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	var names []string
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".sql") || strings.HasSuffix(e.Name(), ".down.sql") {
			continue
		}
		names = append(names, e.Name())
	}
	sort.Strings(names)
	return names, nil
}

// Target names the one database all three modes share, and refuses settings
// where they do not: the platform tables replace each mode's own copy, which
// only works when every mode can see them.
//
// dsns maps each mode to its database URL; schemaOf reads the schema a URL
// puts its tables in. The returned URL is the shared database with its
// search_path left as the taxi URL had it; every platform statement names its
// schema, so that does not matter.
func Target(dsns map[string]string, schemaOf func(string) (database, schema string, err error)) (string, error) {
	var database, url string
	for _, mode := range Modes {
		dsn := strings.TrimSpace(dsns[mode])
		if dsn == "" {
			return "", fmt.Errorf("platform tables need every mode in the shared database; %s has no database URL", mode)
		}
		db, schema, err := schemaOf(dsn)
		if err != nil {
			return "", fmt.Errorf("%s: %w", mode, err)
		}
		if schema != mode {
			return "", fmt.Errorf("platform tables need each mode in its own schema; %s's database URL puts it in schema %q", mode, schema)
		}
		if database == "" {
			database, url = db, dsn
			continue
		}
		if db != database {
			return "", fmt.Errorf("platform tables need every mode in one database; %s is in %s, not %s", mode, db, database)
		}
	}
	return url, nil
}
