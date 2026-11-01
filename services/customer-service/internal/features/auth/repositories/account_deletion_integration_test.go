package authrepositories

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	profilemodels "cosmicforge/logistics/services/customer-service/internal/features/profile/models"
	profilerepositories "cosmicforge/logistics/services/customer-service/internal/features/profile/repositories"
)

func TestAccountDeletionIntegration(t *testing.T) {
	dsn := os.Getenv("CUSTOMER_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("requires isolated CUSTOMER_TEST_DATABASE_URL")
	}
	ctx := context.Background()
	db, err := pgxpool.New(ctx, dsn)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	applyMigrations(t, ctx, db)

	customers := profilerepositories.NewPostgresCustomerRepository(db)
	phone := "+23480" + uuid.NewString()[:8]
	original, err := customers.UpsertByPhone(ctx, phone, profilemodels.Signup{})
	if err != nil {
		t.Fatal(err)
	}
	id := original.ID
	mustExec(t, ctx, db, `INSERT INTO saved_locations(customer_id,title,address,latitude,longitude) VALUES($1,'Home','1 Road',6.5,3.3)`, id)
	mustExec(t, ctx, db, `INSERT INTO emergency_contacts(customer_id,name,phone,relationship) VALUES($1,'Ada','+2348000000000','sister')`, id)
	mustExec(t, ctx, db, `INSERT INTO customer_sessions(id,customer_id,refresh_token_hash,expires_at) VALUES($1,$2,'h',now()+interval '1 day')`, uuid.NewString(), id)
	mustExec(t, ctx, db, `INSERT INTO customer_auth_events(customer_id,phone,event_type) VALUES($1,$2,'login')`, id, phone)

	repo := NewPostgresAccountDeletionRepository(db)
	deleted, err := repo.DeleteAccount(ctx, id)
	if err != nil || !deleted {
		t.Fatalf("DeleteAccount() = %v, %v", deleted, err)
	}
	if again, err := repo.DeleteAccount(ctx, id); err != nil || again {
		t.Fatalf("second DeleteAccount() = %v, %v; want idempotent no-op", again, err)
	}

	var status string
	var remainingPhone *string
	if err := db.QueryRow(ctx, `SELECT status, phone FROM customers WHERE id=$1 AND deleted_at IS NOT NULL`, id).Scan(&status, &remainingPhone); err != nil {
		t.Fatal(err)
	}
	if status != profilemodels.StatusDeleted || remainingPhone != nil {
		t.Fatalf("customer not anonymised: status=%s phone=%v", status, remainingPhone)
	}
	for query, want := range map[string]int{
		`SELECT count(*) FROM saved_locations WHERE customer_id=$1`:                                       0,
		`SELECT count(*) FROM emergency_contacts WHERE customer_id=$1`:                                    0,
		`SELECT count(*) FROM customer_sessions WHERE customer_id=$1 AND revoked_at IS NULL`:              0,
		`SELECT count(*) FROM customer_auth_events WHERE customer_id=$1 AND phone IS NOT NULL`:            0,
		`SELECT count(*) FROM customer_auth_events WHERE customer_id=$1 AND event_type='account_deleted'`: 1,
	} {
		var got int
		if err := db.QueryRow(ctx, query, id).Scan(&got); err != nil {
			t.Fatal(err)
		}
		if got != want {
			t.Fatalf("%s = %d, want %d", query, got, want)
		}
	}

	if _, err := customers.GetByID(ctx, id); err == nil {
		t.Fatal("deleted customer must not resolve")
	}
	fresh, err := customers.UpsertByPhone(ctx, phone, profilemodels.Signup{})
	if err != nil {
		t.Fatal(err)
	}
	if fresh.ID == id {
		t.Fatal("signing in again must create a new customer, not resurrect the deleted one")
	}
}

func applyMigrations(t *testing.T, ctx context.Context, db *pgxpool.Pool) {
	t.Helper()
	_, file, _, _ := runtime.Caller(0)
	files, err := filepath.Glob(filepath.Join(filepath.Dir(file), "../../../../migrations/*.sql"))
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(files)
	for _, path := range files {
		content, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := db.Exec(ctx, string(content)); err != nil {
			t.Fatalf("%s: %v", filepath.Base(path), err)
		}
	}
}

func mustExec(t *testing.T, ctx context.Context, db *pgxpool.Pool, sql string, args ...any) {
	t.Helper()
	if _, err := db.Exec(ctx, sql, args...); err != nil {
		t.Fatal(err)
	}
}
