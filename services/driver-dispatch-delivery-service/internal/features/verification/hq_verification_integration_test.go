package verification

import (
	"context"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"

	vi "cosmicforge/logistics/shared/go/verificationintake"
)

func TestHQVerificationMigrationEmbedsSharedSchemaVerbatim(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "migrations", "000084_verification_intake.up.sql"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(strings.ReplaceAll(string(raw), "\r\n", "\n"), vi.SourceSchema) {
		t.Fatal("000084 does not embed verificationintake.SourceSchema verbatim")
	}
}

func hqPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	dsn := os.Getenv("DISPATCH_HQ_VERIFICATION_TEST_DATABASE_URL")
	if dsn == "" {
		t.Skip("DISPATCH_HQ_VERIFICATION_TEST_DATABASE_URL is required")
	}
	pool, err := pgxpool.New(context.Background(), dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	// Dedicated database: reset and apply every migration.
	if _, err = pool.Exec(context.Background(), `DROP SCHEMA public CASCADE; CREATE SCHEMA public`); err != nil {
		t.Fatal(err)
	}
	files, err := filepath.Glob(filepath.Join("..", "..", "..", "migrations", "*.up.sql"))
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(files)
	for _, file := range files {
		sql, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = pool.Exec(context.Background(), string(sql)); err != nil {
			t.Fatalf("apply %s: %v", filepath.Base(file), err)
		}
	}
	return pool
}

func event(caseID, subjectType, subjectID, decision, status, reason string, version int64) vi.DecisionEvent {
	return vi.DecisionEvent{ContractVersion: vi.DecisionContract, EventID: uuid.NewString(), CaseID: caseID, Product: vi.Product, SourceService: vi.SourceDispatch,
		SubjectType: subjectType, SubjectID: subjectID, SubmissionRef: "s", Decision: decision, Status: status, ReasonCode: reason, SourceVersion: version, DecidedAt: time.Now().UTC()}
}

func TestHQVerificationIntakeAndDecisionsDriveDispatchState(t *testing.T) {
	pool := hqPool(t)
	ctx := context.Background()
	rider := uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO providers(id,phone,verification_status) VALUES($1,$2,'unverified')`, rider, "+234"+rider[:10]); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO provider_availability(provider_id) VALUES($1)`, rider); err != nil {
		t.Fatal(err)
	}
	for step, status := range map[string]string{"identity": "submitted", "face": "submitted", "licence": "pending", "vehicle": "pending", "guarantor": "approved", "emergency": "approved"} {
		if _, err := pool.Exec(ctx, `INSERT INTO verification_steps(provider_id,step,status,submitted_at) VALUES($1,$2,$3,now())`, rider, step, status); err != nil {
			t.Fatal(err)
		}
	}
	if _, err := pool.Exec(ctx, `INSERT INTO verification_documents(step_id,provider_id,document_type,file_url,mime_type)
		SELECT id, provider_id, 'govt_id', 'https://media.example/govt-id.jpg', 'image/jpeg' FROM verification_steps WHERE provider_id=$1 AND step='identity'`, rider); err != nil {
		t.Fatal(err)
	}
	var bike string
	if err := pool.QueryRow(ctx, `INSERT INTO bikes(provider_id,bike_type,brand,model,year,color,plate_number) VALUES($1,'motorcycle','Bajaj','Boxer',2022,'red',$2) RETURNING id::text`, rider, "LAG-"+rider[:6]).Scan(&bike); err != nil {
		t.Fatal(err)
	}

	sweeper := NewHQSweeper(pool)
	n, err := sweeper.SweepOnce(ctx, 50)
	if err != nil || n != 2 {
		t.Fatalf("first sweep enqueued %d (%v), want rider + bike", n, err)
	}
	if n, err = sweeper.SweepOnce(ctx, 50); err != nil || n != 0 {
		t.Fatalf("re-sweep enqueued %d (%v): intake is not idempotent", n, err)
	}
	var riderStatus, bikeStatus string
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM providers WHERE id=$1`, rider).Scan(&riderStatus)
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM bikes WHERE id::text=$1`, bike).Scan(&bikeStatus)
	if riderStatus != "pending_review" || bikeStatus != "pending" {
		t.Fatalf("under review states: rider=%s bike=%s", riderStatus, bikeStatus)
	}
	var docs int
	if err = pool.QueryRow(ctx, `SELECT jsonb_array_length(payload->'documents') FROM verification_intake_outbox WHERE subject_type='DISPATCH_RIDER'`).Scan(&docs); err != nil || docs != 1 {
		t.Fatalf("rider documents=%d %v", docs, err)
	}

	receiver := &vi.Receiver{DB: pool, Source: vi.SourceDispatch, Applier: NewPostgresRepository(pool)}
	receive := func(e vi.DecisionEvent, want string) {
		t.Helper()
		got, err := receiver.Receive(ctx, e)
		if err != nil || got != want {
			t.Fatalf("receive %s %s: %s %v (want %s)", e.SubjectType, e.Decision, got, err, want)
		}
	}
	riderCase, bikeCase := uuid.NewString(), uuid.NewString()

	// Rider approved while the bike is still pending: not yet online.
	approveRider := event(riderCase, vi.SubjectDispatchRider, rider, vi.DecisionApprove, vi.StatusVerified, "", 2)
	receive(approveRider, vi.OutcomeApplied)
	receive(approveRider, vi.OutcomeApplied) // duplicate delivery returns the first outcome
	var online bool
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM providers WHERE id=$1`, rider).Scan(&riderStatus)
	_ = pool.QueryRow(ctx, `SELECT verified_to_go_online FROM provider_availability WHERE provider_id=$1`, rider).Scan(&online)
	if riderStatus != "pending_review" || online {
		t.Fatalf("rider approved without a verified bike: %s online=%t", riderStatus, online)
	}

	// The bike approval completes the gate.
	receive(event(bikeCase, vi.SubjectVehicle, bike, vi.DecisionApprove, vi.StatusVerified, "", 2), vi.OutcomeApplied)
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM providers WHERE id=$1`, rider).Scan(&riderStatus)
	_ = pool.QueryRow(ctx, `SELECT verified_to_go_online FROM provider_availability WHERE provider_id=$1`, rider).Scan(&online)
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM bikes WHERE id::text=$1`, bike).Scan(&bikeStatus)
	if riderStatus != "verified" || !online || bikeStatus != "verified" {
		t.Fatalf("gate: rider=%s online=%t bike=%s", riderStatus, online, bikeStatus)
	}

	// Only applied decisions create notices, addressed to the vehicle owner.
	var notices int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM verification_notice_outbox WHERE provider_id=$1`, rider).Scan(&notices); err != nil || notices != 2 {
		t.Fatalf("expected two distinct notices, got %d: %v", notices, err)
	}
	receive(event(bikeCase, vi.SubjectVehicle, bike, vi.DecisionSuspend, vi.StatusSuspended, "FRAUD_SIGNAL", 3), vi.OutcomeApplied)
	if err := pool.QueryRow(ctx, `SELECT verified_to_go_online FROM provider_availability WHERE provider_id=$1`, rider).Scan(&online); err != nil || online {
		t.Fatalf("suspended bike still eligible: %v", err)
	}
	receive(event(bikeCase, vi.SubjectVehicle, bike, vi.DecisionApprove, vi.StatusVerified, "", 4), vi.OutcomeApplied)
	if err := pool.QueryRow(ctx, `SELECT verified_to_go_online FROM provider_availability WHERE provider_id=$1`, rider).Scan(&online); err != nil || !online {
		t.Fatalf("bike restore did not recompute gate: %v", err)
	}
	// Suspension stops the rider and records the marketplace event.
	receive(event(riderCase, vi.SubjectDispatchRider, rider, vi.DecisionSuspend, vi.StatusSuspended, "FRAUD_SIGNAL", 3), vi.OutcomeApplied)
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM providers WHERE id=$1`, rider).Scan(&riderStatus)
	_ = pool.QueryRow(ctx, `SELECT verified_to_go_online FROM provider_availability WHERE provider_id=$1`, rider).Scan(&online)
	var events int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM dispatch_marketplace_outbox WHERE aggregate_id=$1 AND event_type=$2`, rider, TopicVerificationSuspended).Scan(&events)
	if riderStatus != "suspended" || online || events != 1 {
		t.Fatalf("suspend: %s online=%t events=%d", riderStatus, online, events)
	}
	// A late, older decision for the same case changes nothing.
	receive(event(riderCase, vi.SubjectDispatchRider, rider, vi.DecisionApprove, vi.StatusVerified, "", 2), vi.OutcomeStale)
	_ = pool.QueryRow(ctx, `SELECT verification_status FROM providers WHERE id=$1`, rider).Scan(&riderStatus)
	if riderStatus != "suspended" {
		t.Fatalf("stale approval reinstated the rider: %s", riderStatus)
	}
	// Unknown subject is recorded, never retried forever.
	receive(event(uuid.NewString(), vi.SubjectVehicle, uuid.NewString(), vi.DecisionApprove, vi.StatusVerified, "", 2), vi.OutcomeSubjectNotFound)
}

func TestHQVerificationMoreInfoReopensRiderSubmission(t *testing.T) {
	pool := hqPool(t)
	ctx := context.Background()
	rider := uuid.NewString()
	if _, err := pool.Exec(ctx, `INSERT INTO providers(id,phone,verification_status) VALUES($1,$2,'unverified')`, rider, "+234"+rider[:10]); err != nil {
		t.Fatal(err)
	}
	for _, step := range []string{"identity", "face"} {
		if _, err := pool.Exec(ctx, `INSERT INTO verification_steps(provider_id,step,status,submitted_at) VALUES($1,$2,'submitted',now())`, rider, step); err != nil {
			t.Fatal(err)
		}
	}
	sweeper := NewHQSweeper(pool)
	if n, err := sweeper.SweepOnce(ctx, 50); err != nil || n != 1 {
		t.Fatalf("sweep %d %v", n, err)
	}
	receiver := &vi.Receiver{DB: pool, Source: vi.SourceDispatch, Applier: NewPostgresRepository(pool)}
	if out, err := receiver.Receive(ctx, event(uuid.NewString(), vi.SubjectDispatchRider, rider, vi.DecisionRequestMoreInfo, vi.StatusMoreInfoRequired, "DOCUMENT_EXPIRED", 2)); err != nil || out != vi.OutcomeApplied {
		t.Fatalf("more info: %s %v", out, err)
	}
	var steps int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM verification_steps WHERE provider_id=$1 AND status='rejected' AND rejection_reason='HQ_MORE_INFO:DOCUMENT_EXPIRED'`, rider).Scan(&steps)
	if steps != 2 {
		t.Fatalf("steps reopened=%d", steps)
	}
	// The rider resubmits: a new submission, so a new case.
	if _, err := pool.Exec(ctx, `UPDATE verification_steps SET status='submitted', submitted_at=now()+interval '1 second' WHERE provider_id=$1`, rider); err != nil {
		t.Fatal(err)
	}
	if n, err := sweeper.SweepOnce(ctx, 50); err != nil || n != 1 {
		t.Fatalf("resubmission sweep %d %v", n, err)
	}
}
