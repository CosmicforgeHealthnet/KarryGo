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

	"cosmicforge/logistics/services/driver-service/taxi/internal/database"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

func serviceRoot(t *testing.T) string {
	_, file, _, _ := runtime.Caller(0)
	return filepath.Clean(filepath.Join(filepath.Dir(file), "..", "..", ".."))
}

func TestMigrationEmbedsSharedSchemaVerbatim(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join(serviceRoot(t), "migrations", "036_verification_intake.up.sql"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(strings.ReplaceAll(string(raw), "\r\n", "\n"), vi.SourceSchema) {
		t.Fatal("036 does not embed verificationintake.SourceSchema verbatim")
	}
}

func pool(t *testing.T) *pgxpool.Pool {
	dsn := os.Getenv("TAXI_HQ_VERIFICATION_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("TAXI_HQ_VERIFICATION_TEST_DATABASE_URL is required")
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
	return vi.DecisionEvent{ContractVersion: vi.DecisionContract, EventID: uuid.NewString(), CaseID: uuid.NewString(), Product: vi.Product, SourceService: vi.SourceTaxi,
		SubjectType: subjectType, SubjectID: subject, SubmissionRef: "s", Decision: decision, Status: status, ReasonCode: reason, SourceVersion: version, DecidedAt: time.Now().UTC()}
}

func TestTaxiDriversAndVehiclesAreDecidedByHQ(t *testing.T) {
	db := pool(t)
	ctx := context.Background()
	driver := uuid.NewString()
	if _, err := db.Exec(ctx, `INSERT INTO taxi_providers(id,phone,onboarding_status,gov_id_url,driver_license_url,vehicle_reg_url) VALUES($1,$2,'complete','https://m/gov','https://m/dl','')`, driver, "+234"+driver[:10]); err != nil {
		t.Fatal(err)
	}
	var vehicle string
	if err := db.QueryRow(ctx, `INSERT INTO vehicles(provider_id,vehicle_class,plate_number) VALUES($1,'economy',$2) RETURNING id::text`, driver, "LAG-"+driver[:6]).Scan(&vehicle); err != nil {
		t.Fatal(err)
	}
	sweeper := NewSweeper(db)
	if n, err := sweeper.SweepOnce(ctx, 50); err != nil || n != 2 {
		t.Fatalf("sweep enqueued %d %v", n, err)
	}
	if n, err := sweeper.SweepOnce(ctx, 50); err != nil || n != 0 {
		t.Fatalf("re-sweep enqueued %d %v", n, err)
	}
	var identity, vstatus, vdim, account, operational string
	read := func() {
		_ = db.QueryRow(ctx, `SELECT identity_verification_status, vehicle_verification_status, account_status, vehicle_operational_status FROM taxi_providers WHERE id=$1`, driver).Scan(&identity, &vdim, &account, &operational)
		_ = db.QueryRow(ctx, `SELECT verification_status FROM vehicles WHERE id::text=$1`, vehicle).Scan(&vstatus)
	}
	read()
	if identity != "pending" || vstatus != "pending" || vdim != "pending" {
		t.Fatalf("under review: identity=%s vehicle=%s dim=%s", identity, vstatus, vdim)
	}
	receiver := &vi.Receiver{DB: db, Source: vi.SourceTaxi, Applier: Applier{}}
	must := func(e vi.DecisionEvent) {
		t.Helper()
		if out, err := receiver.Receive(ctx, e); err != nil || out != vi.OutcomeApplied {
			t.Fatalf("receive %s %s: %s %v", e.SubjectType, e.Decision, out, err)
		}
	}
	must(decision(vi.SubjectVehicle, vehicle, vi.DecisionApprove, vi.StatusVerified, "", 2))
	must(decision(vi.SubjectTaxiDriver, driver, vi.DecisionApprove, vi.StatusVerified, "", 2))
	read()
	if identity != "verified" || vstatus != "verified" || vdim != "verified" || operational != "active" {
		t.Fatalf("approved: identity=%s vehicle=%s dim=%s operational=%s", identity, vstatus, vdim, operational)
	}
	must(decision(vi.SubjectTaxiDriver, driver, vi.DecisionSuspend, vi.StatusSuspended, "FRAUD_SIGNAL", 3))
	read()
	if account != "suspended" {
		t.Fatalf("suspend: account=%s", account)
	}
	must(decision(vi.SubjectVehicle, vehicle, vi.DecisionReject, vi.StatusRejected, "DOCUMENT_MISMATCH", 3))
	read()
	if vstatus != "rejected" || vdim != "failed" || operational != "inactive" {
		t.Fatalf("vehicle reject: vehicle=%s dim=%s", vstatus, vdim)
	}
	// REQUEST_MORE_INFO sends the driver back to resubmit; only new documents
	// open a new case.
	must(decision(vi.SubjectTaxiDriver, driver, vi.DecisionRequestMoreInfo, vi.StatusMoreInfoRequired, "DOCUMENT_EXPIRED", 4))
	if _, err := db.Exec(ctx, `UPDATE taxi_providers SET account_status='active' WHERE id=$1`, driver); err != nil {
		t.Fatal(err)
	}
	if n, _ := sweeper.SweepOnce(ctx, 50); n != 0 {
		t.Fatalf("same documents re-submitted: %d", n)
	}
	if _, err := db.Exec(ctx, `UPDATE taxi_providers SET gov_id_url='https://m/gov-v2' WHERE id=$1`, driver); err != nil {
		t.Fatal(err)
	}
	if n, _ := sweeper.SweepOnce(ctx, 50); n != 1 {
		t.Fatalf("new documents not submitted: %d", n)
	}
}
