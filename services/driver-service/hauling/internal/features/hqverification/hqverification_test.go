package hqverification

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/driver-service/hauling/internal/database"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

func serviceRoot(t *testing.T) string {
	_, file, _, _ := runtime.Caller(0)
	return filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", ".."))
}

func TestMigrationEmbedsSharedSchemaVerbatim(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join(serviceRoot(t), "migrations", "041_verification_intake.up.sql"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(strings.ReplaceAll(string(raw), "\r\n", "\n"), vi.SourceSchema) {
		t.Fatal("041 does not embed verificationintake.SourceSchema verbatim")
	}
}

func pool(t *testing.T) *pgxpool.Pool {
	dsn := os.Getenv("HAULING_HQ_VERIFICATION_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("HAULING_HQ_VERIFICATION_TEST_DATABASE_URL is required")
	}
	db, err := pgxpool.New(context.Background(), dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(db.Close)
	if _, err = db.Exec(context.Background(), `DROP SCHEMA public CASCADE; CREATE SCHEMA public`); err != nil {
		t.Fatal(err)
	}
	previous, _ := os.Getwd()
	if err = os.Chdir(serviceRoot(t)); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = os.Chdir(previous) }()
	if err = database.ApplyMigrations(context.Background(), db); err != nil {
		t.Fatal(err)
	}
	return db
}

func decision(subjectType, subject, decision, status, reason string, version int64) vi.DecisionEvent {
	return vi.DecisionEvent{ContractVersion: vi.DecisionContract, EventID: uuid.NewString(), CaseID: uuid.NewString(), Product: vi.Product, SourceService: vi.SourceHauling,
		SubjectType: subjectType, SubjectID: subject, SubmissionRef: "s", Decision: decision, Status: status, ReasonCode: reason, SourceVersion: version, DecidedAt: time.Now().UTC()}
}

func TestTruckProvidersAndTrucksGetHQVerification(t *testing.T) {
	db := pool(t)
	ctx := context.Background()
	provider := uuid.NewString()
	if _, err := db.Exec(ctx, `INSERT INTO truck_providers(id,phone,gov_id_url,driver_license_url) VALUES($1,$2,'https://m/gov','https://m/dl')`, provider, "+234"+provider[:10]); err != nil {
		t.Fatal(err)
	}
	var truck string
	if err := db.QueryRow(ctx, `INSERT INTO trucks(provider_id,truck_type,capacity_kg,plate_number) VALUES($1,'flatbed',10000,$2) RETURNING id::text`, provider, "TRK-"+provider[:6]).Scan(&truck); err != nil {
		t.Fatal(err)
	}
	// A provider approved under the old local process keeps working.
	legacy := uuid.NewString()
	if _, err := db.Exec(ctx, `INSERT INTO truck_providers(id,phone,onboarding_status,verification_status,gov_id_url,driver_license_url) VALUES($1,$2,'complete','verified','https://m/g','https://m/d')`, legacy, "+234"+legacy[:10]); err != nil {
		t.Fatal(err)
	}
	sweeper := NewSweeper(db)
	if n, err := sweeper.SweepOnce(ctx, 50); err != nil || n != 2 {
		t.Fatalf("sweep %d %v", n, err)
	}
	if n, err := sweeper.SweepOnce(ctx, 50); err != nil || n != 0 {
		t.Fatalf("re-sweep %d %v", n, err)
	}
	var pv, onboarding, status, tv, tstatus string
	read := func() {
		_ = db.QueryRow(ctx, `SELECT verification_status, onboarding_status, status FROM truck_providers WHERE id=$1`, provider).Scan(&pv, &onboarding, &status)
		_ = db.QueryRow(ctx, `SELECT verification_status, status FROM trucks WHERE id::text=$1`, truck).Scan(&tv, &tstatus)
	}
	read()
	if pv != "pending_review" || tv != "pending_review" || tstatus == "active" {
		t.Fatalf("under review: provider=%s truck=%s", pv, tv)
	}
	receiver := &vi.Receiver{DB: db, Source: vi.SourceHauling, Applier: Applier{}}
	must := func(e vi.DecisionEvent) {
		t.Helper()
		if out, err := receiver.Receive(ctx, e); err != nil || out != vi.OutcomeApplied {
			t.Fatalf("receive %s %s: %s %v", e.SubjectType, e.Decision, out, err)
		}
	}
	must(decision(vi.SubjectTruckProvider, provider, vi.DecisionApprove, vi.StatusVerified, "", 2))
	must(decision(vi.SubjectVehicle, truck, vi.DecisionApprove, vi.StatusVerified, "", 2))
	read()
	if pv != "verified" || onboarding != "complete" || status != "active" || tv != "verified" || tstatus != "active" {
		t.Fatalf("approve: %s %s %s %s %s", pv, onboarding, status, tv, tstatus)
	}
	must(decision(vi.SubjectTruckProvider, provider, vi.DecisionSuspend, vi.StatusSuspended, "FRAUD_SIGNAL", 3))
	must(decision(vi.SubjectVehicle, truck, vi.DecisionSuspend, vi.StatusSuspended, "FRAUD_SIGNAL", 3))
	read()
	if pv != "suspended" || status != "suspended" || tv != "suspended" || tstatus != "inactive" {
		t.Fatalf("suspend: %s %s %s %s", pv, status, tv, tstatus)
	}
	// Approval lifts an HQ suspension.
	must(decision(vi.SubjectTruckProvider, provider, vi.DecisionApprove, vi.StatusVerified, "", 4))
	read()
	if pv != "verified" || status != "active" {
		t.Fatalf("reinstate: %s %s", pv, status)
	}
}
