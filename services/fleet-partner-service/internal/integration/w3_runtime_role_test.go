package integration_test

import (
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"
)

// TestW3RuntimeRoleIsLeastPrivilege applies scripts/db/runtime-role.sql
// (spec 57.8) twice to the test database and proves the runtime role can
// read and write ordinary tables but cannot UPDATE or DELETE an append-only
// table and cannot run DDL.
func TestW3RuntimeRoleIsLeastPrivilege(t *testing.T) {
	pool := testPool(t)
	ctx := t.Context()
	_, file, _, _ := runtime.Caller(0)
	script, err := os.ReadFile(filepath.Join(filepath.Dir(file), "..", "..", "scripts", "db", "runtime-role.sql"))
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 2; i++ { // idempotent
		if _, err := pool.Exec(ctx, string(script)); err != nil {
			t.Fatalf("apply %d: %v", i+1, err)
		}
	}
	org := createOrganization(t, pool, "Runtime Role Co", "RC-W3-ROLE-1")
	asRuntime := func(statement string, args ...any) error {
		tx, err := pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer func() { _ = tx.Rollback(ctx) }()
		if _, err := tx.Exec(ctx, `SET LOCAL ROLE fleet_partner_runtime`); err != nil {
			t.Fatal(err)
		}
		_, err = tx.Exec(ctx, statement, args...)
		return err
	}
	denied := func(err error) bool {
		var pg *pgconn.PgError
		return errors.As(err, &pg) && pg.Code == "42501"
	}
	if err := asRuntime(`SELECT count(*) FROM fleet_partner_audit_records`); err != nil {
		t.Fatalf("runtime cannot read: %v", err)
	}
	if err := asRuntime(`UPDATE fleet_partner_organizations SET updated_at = now() WHERE id = $1`, org.ID); err != nil {
		t.Fatalf("runtime cannot update an ordinary table: %v", err)
	}
	for _, statement := range []string{
		`UPDATE fleet_partner_audit_records SET reason = 'x' WHERE false`,
		`DELETE FROM fleet_partner_provider_decline_events WHERE false`,
		`UPDATE fleet_partner_receivable_ledger_entries SET amount_minor = 1 WHERE false`,
		`TRUNCATE fleet_partner_stock_movements`,
	} {
		if err := asRuntime(statement); !denied(err) {
			t.Fatalf("%s: want permission denied, got %v", statement, err)
		}
	}
	for _, statement := range []string{
		`CREATE TABLE fleet_partner_w3_ddl_probe (id int)`,
		`ALTER TABLE fleet_partner_organizations ADD COLUMN w3_probe int`,
		`DROP TABLE fleet_partner_dead_letter_messages`,
	} {
		if err := asRuntime(statement); !denied(err) {
			t.Fatalf("%s: want permission denied, got %v", statement, err)
		}
	}
}
