package providers_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sort"
	"testing"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/verification-compliance-service/internal/features/providers"
	"cosmicforge/logistics/services/verification-compliance-service/internal/testdb"
	"cosmicforge/logistics/shared/go/serviceauth"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

func TestIntakeContractCallerIsTheOnlyOrigin(t *testing.T) {
	pool := testdb.Fresh(t)
	secrets := serviceauth.Secrets{vi.SourceDispatch: []byte("d"), vi.SourceTaxi: []byte("t"), "vendor-service": []byte("v")}
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	providers.Register(engine.Group("/api/v1/verification-compliance"), providers.New(pool, true, []string{vi.SourceDispatch, vi.SourceTaxi}), serviceauth.NewVerifier(secrets, time.Minute))
	send := func(caller string, body any) int {
		raw, _ := json.Marshal(body)
		req := httptest.NewRequest(http.MethodPost, vi.IntakePath, bytes.NewReader(raw))
		if err := serviceauth.SignRequest(req, caller, secrets[caller], raw, time.Now()); err != nil {
			t.Fatal(err)
		}
		w := httptest.NewRecorder()
		engine.ServeHTTP(w, req)
		return w.Code
	}
	rider := intake(vi.SourceDispatch, vi.SubjectDispatchRider, "rider-http", "s1")
	if code := send(vi.SourceDispatch, rider); code != http.StatusCreated {
		t.Fatalf("create=%d", code)
	}
	if code := send(vi.SourceDispatch, rider); code != http.StatusOK {
		t.Fatalf("replay=%d", code)
	}
	if code := send(vi.SourceTaxi, rider); code != http.StatusForbidden {
		t.Fatalf("taxi submitting a dispatch rider=%d", code)
	}
	if code := send("vendor-service", rider); code != http.StatusForbidden {
		t.Fatalf("non-allowlisted caller=%d", code)
	}
	foreign := intake(vi.SourceDispatch, vi.SubjectTaxiDriver, "d1", "s1")
	if code := send(vi.SourceDispatch, foreign); code != http.StatusUnprocessableEntity {
		t.Fatalf("foreign subject type=%d", code)
	}
	changed := rider
	changed.Documents = []vi.Document{{Kind: "GOVT_ID", URL: "https://media.example/other"}}
	if code := send(vi.SourceDispatch, changed); code != http.StatusConflict {
		t.Fatalf("idempotency conflict=%d", code)
	}
	disabled := gin.New()
	providers.Register(disabled.Group("/api/v1/verification-compliance"), providers.New(pool, false, []string{vi.SourceDispatch}), serviceauth.NewVerifier(secrets, time.Minute))
	raw, _ := json.Marshal(intake(vi.SourceDispatch, vi.SubjectDispatchRider, "rider-off", "s1"))
	req := httptest.NewRequest(http.MethodPost, vi.IntakePath, bytes.NewReader(raw))
	_ = serviceauth.SignRequest(req, vi.SourceDispatch, secrets[vi.SourceDispatch], raw, time.Now())
	w := httptest.NewRecorder()
	disabled.ServeHTTP(w, req)
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("disabled intake=%d", w.Code)
	}
}

func TestMigration008ReplaysCleanly(t *testing.T) {
	pool := testdb.Fresh(t)
	ctx := t.Context()
	read := func(name string) string {
		raw, err := os.ReadFile(filepath.Join(testdb.MigrationsDir(), name))
		if err != nil {
			t.Fatal(err)
		}
		return string(raw)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO vendor_verification_cases(client_reference,business_id,dimension,subject_type,subject_ref,request_fingerprint,idempotency_key) VALUES('c1','biz-1','BUSINESS','BUSINESS','biz-1','fp','k1')`); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, read("000008_unified_verification_origin.down.sql")); err != nil {
		t.Fatalf("down: %v", err)
	}
	var exists bool
	if err := pool.QueryRow(ctx, `SELECT to_regclass('provider_verification_cases') IS NOT NULL OR EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name='vendor_verification_cases' AND column_name='origin_subject_type')`).Scan(&exists); err != nil || exists {
		t.Fatalf("down left 008 objects behind: %v", err)
	}
	if _, err := pool.Exec(ctx, read("000008_unified_verification_origin.up.sql")); err != nil {
		t.Fatalf("re-up: %v", err)
	}
	// Bring the replayed schema back to the latest version.
	later, err := filepath.Glob(filepath.Join(testdb.MigrationsDir(), "*.up.sql"))
	if err != nil {
		t.Fatal(err)
	}
	sort.Strings(later)
	for _, path := range later {
		if name := filepath.Base(path); name > "000008_unified_verification_origin.up.sql" {
			if _, err := pool.Exec(ctx, read(name)); err != nil {
				t.Fatalf("re-up %s: %v", name, err)
			}
		}
	}
	var label string
	if err := pool.QueryRow(ctx, `SELECT subject_type FROM verification_case_index WHERE case_kind='vendor-cases'`).Scan(&label); err != nil || label != "VENDOR" {
		t.Fatalf("existing row not relabelled on re-apply: %q %v", label, err)
	}
	// Once a decision exists the rollback refuses to discard it.
	c, _, err := providers.Intake(ctx, pool, intake(vi.SourceHauling, vi.SubjectVehicle, "truck-9", "s1"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err = decide(t, pool, providers.DecisionInput{CaseID: c.ID, Decision: vi.DecisionApprove, ExpectedVersion: 1, DecidedBy: "staff:x", OperationRef: "op-1"}); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, read("000008_unified_verification_origin.down.sql")); err == nil {
		t.Fatal("down discarded provider decisions")
	}
}
