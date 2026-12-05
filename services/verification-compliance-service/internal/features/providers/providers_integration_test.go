package providers_test

import (
	"context"
	"errors"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/verification-compliance-service/internal/features/providers"
	"cosmicforge/logistics/services/verification-compliance-service/internal/testdb"
	"cosmicforge/logistics/shared/go/serviceauth"
	vi "cosmicforge/logistics/shared/go/verificationintake"
)

func intake(source, subjectType, subject, submission string) vi.IntakeRequest {
	r := vi.IntakeRequest{ContractVersion: vi.IntakeContract, Product: vi.Product, SourceService: source, SubjectType: subjectType, SubjectID: subject,
		SubmissionRef: submission, Documents: []vi.Document{{Kind: "GOVT_ID", URL: "https://media.example/doc/" + submission}, {Kind: "SELFIE", MediaObjectID: "media-" + submission}}, SubmittedAt: time.Now().UTC()}
	r.IdempotencyKey = vi.IdempotencyKey(source, subjectType, subject, submission)
	return r
}

func decide(t *testing.T, pool *pgxpool.Pool, in providers.DecisionInput) (providers.DecisionResult, error) {
	t.Helper()
	var out providers.DecisionResult
	err := pgx.BeginFunc(context.Background(), pool, func(tx pgx.Tx) error {
		var err error
		out, err = providers.ApplyDecision(context.Background(), tx, in)
		return err
	})
	return out, err
}

func TestProviderIntakeIsIdempotentAndCarriesOrigin(t *testing.T) {
	pool := testdb.Fresh(t)
	ctx := context.Background()
	rider := "rider-" + uuid.NewString()
	req := intake(vi.SourceDispatch, vi.SubjectDispatchRider, rider, "sub-1")

	// Concurrent retries of one submission open exactly one case.
	var wg sync.WaitGroup
	ids := make(chan string, 8)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			c, _, err := providers.Intake(ctx, pool, req)
			if err != nil {
				t.Error(err)
				return
			}
			ids <- c.ID
		}()
	}
	wg.Wait()
	close(ids)
	first := ""
	for id := range ids {
		if first == "" {
			first = id
		} else if id != first {
			t.Fatalf("duplicate case opened: %s %s", first, id)
		}
	}
	var count int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM provider_verification_cases WHERE subject_id=$1`, rider).Scan(&count); err != nil || count != 1 {
		t.Fatalf("cases=%d err=%v", count, err)
	}
	// Same key, different content: a conflict, never an overwrite.
	changed := req
	changed.Documents = []vi.Document{{Kind: "GOVT_ID", URL: "https://media.example/other"}}
	if _, _, err := providers.Intake(ctx, pool, changed); !errors.Is(err, providers.ErrFingerprint) {
		t.Fatalf("fingerprint conflict not detected: %v", err)
	}
	// The unified inbox labels it with product, service and subject type.
	var product, source, subjectType, kind, status string
	if err := pool.QueryRow(ctx, `SELECT product, source_service, subject_type, case_kind, status FROM verification_case_index WHERE id::text=$1`, first).
		Scan(&product, &source, &subjectType, &kind, &status); err != nil {
		t.Fatal(err)
	}
	if product != "karryam" || source != vi.SourceDispatch || subjectType != vi.SubjectDispatchRider || kind != "provider-cases" || status != vi.StatusPendingReview {
		t.Fatalf("origin label wrong: %s %s %s %s %s", product, source, subjectType, kind, status)
	}
	var docs int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM provider_verification_case_documents WHERE case_id::text=$1`, first).Scan(&docs); err != nil || docs != 2 {
		t.Fatalf("documents=%d %v", docs, err)
	}
	// A resubmission supersedes the open case.
	second, _, err := providers.Intake(ctx, pool, intake(vi.SourceDispatch, vi.SubjectDispatchRider, rider, "sub-2"))
	if err != nil {
		t.Fatal(err)
	}
	old, err := providers.Get(ctx, pool, first)
	if err != nil || old.Status != vi.StatusSuperseded || second.Status != vi.StatusPendingReview {
		t.Fatalf("supersede: %+v %+v %v", old, second, err)
	}
	var standing string
	if err = pool.QueryRow(ctx, `SELECT status FROM provider_verification_records WHERE authority='DISPATCH' AND provider_id=$1`, rider).Scan(&standing); err != nil || standing != "PENDING" {
		t.Fatalf("provider standing %q %v", standing, err)
	}
}

func TestExistingCaseFamiliesAreBackfilledWithOrigin(t *testing.T) {
	pool := testdb.Fresh(t)
	ctx := context.Background()
	if _, err := pool.Exec(ctx, `INSERT INTO vendor_verification_cases(client_reference,business_id,dimension,subject_type,subject_ref,request_fingerprint,idempotency_key) VALUES
		('c1','biz-1','BUSINESS','BUSINESS','biz-1','fp','k1'),('c2','biz-1','LOCATION','BRANCH','branch-9','fp','k2'),('c3','biz-1','BRAND','BRAND','brand-3','fp','k3')`); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO organization_verification_submissions(organization_id,submission_id,idempotency_key,request_fingerprint,snapshot,document_file_ids) VALUES('org_1','vrq_1','ok1','fp','{}','[]')`); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `INSERT INTO asset_capability_cases(authority,provider_id,asset_id,capability_code,product_code,idempotency_key,request_fingerprint) VALUES('HAULING','p1','truck-1','COLD_CHAIN','COLD_CHAIN','ak1','fp')`); err != nil {
		t.Fatal(err)
	}
	rows, err := pool.Query(ctx, `SELECT case_kind, product, source_service, subject_type, subject_id FROM verification_case_index ORDER BY case_kind, subject_id`)
	if err != nil {
		t.Fatal(err)
	}
	var got []string
	for rows.Next() {
		var k, p, s, st, id string
		if err = rows.Scan(&k, &p, &s, &st, &id); err != nil {
			t.Fatal(err)
		}
		got = append(got, strings.Join([]string{k, p, s, st, id}, "|"))
	}
	rows.Close()
	want := []string{
		"asset-capability-cases|karryam|driver-hauling-service|VEHICLE|truck-1",
		"organization-submissions|karryam|fleet-partner-service|COMPANY|org_1",
		"vendor-cases|karryam|vendor-service|VENDOR|biz-1",
		"vendor-cases|karryam|vendor-service|VENDOR_BRANCH|branch-9",
		"vendor-cases|karryam|vendor-service|BRAND|brand-3",
	}
	if strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Fatalf("origin labels:\n%s\nwant:\n%s", strings.Join(got, "\n"), strings.Join(want, "\n"))
	}
}

func TestDecisionStateMachineFencesAndQueuesCallback(t *testing.T) {
	pool := testdb.Fresh(t)
	ctx := context.Background()
	c, _, err := providers.Intake(ctx, pool, intake(vi.SourceTaxi, vi.SubjectTaxiDriver, "driver-1", "s1"))
	if err != nil {
		t.Fatal(err)
	}
	base := providers.DecisionInput{CaseID: c.ID, DecidedBy: "staff:a", OperationRef: uuid.NewString()}
	in := base
	in.Decision, in.ExpectedVersion = vi.DecisionSuspend, 1
	in.ReasonCode = "FRAUD_SIGNAL"
	if _, err = decide(t, pool, in); !errors.Is(err, providers.ErrIllegalTransition) {
		t.Fatalf("suspend of unreviewed case: %v", err)
	}
	in.Decision, in.ReasonCode = vi.DecisionReject, ""
	if _, err = decide(t, pool, in); !errors.Is(err, providers.ErrReasonRequired) {
		t.Fatalf("reject without reason: %v", err)
	}
	in.Decision, in.ExpectedVersion = vi.DecisionApprove, 7
	if _, err = decide(t, pool, in); !errors.Is(err, providers.ErrVersionConflict) {
		t.Fatalf("stale version accepted: %v", err)
	}
	in.ExpectedVersion = 1
	out, err := decide(t, pool, in)
	if err != nil || out.Current.Status != vi.StatusVerified || out.Current.SourceVersion != 2 {
		t.Fatalf("approve: %+v %v", out, err)
	}
	in.Decision, in.ExpectedVersion, in.ReasonCode, in.OperationRef = vi.DecisionSuspend, 2, "COMPLIANCE_LAPSE", uuid.NewString()
	if out, err = decide(t, pool, in); err != nil || out.Current.Status != vi.StatusSuspended {
		t.Fatalf("suspend: %+v %v", out, err)
	}
	var queued int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM verification_outbox WHERE event_type=$1 AND delivery_target=$2 AND aggregate_id=$3`, providers.CallbackEventType, vi.SourceTaxi, c.ID).Scan(&queued); err != nil || queued != 2 {
		t.Fatalf("queued callbacks=%d %v", queued, err)
	}
	var feed int
	if err = pool.QueryRow(ctx, `SELECT count(*) FROM verification_outcome_feed WHERE case_id=$1::uuid AND source_service=$2 AND subject_type='TAXI_DRIVER'`, c.ID, vi.SourceTaxi).Scan(&feed); err != nil || feed != 3 {
		t.Fatalf("outcome feed rows=%d %v", feed, err)
	}
	if _, err = pool.Exec(ctx, `UPDATE provider_verification_case_history SET reason_code='x'`); err == nil {
		t.Fatal("history is not append-only")
	}
}

// End to end: HQ decides, the durable callback reaches the source service's
// receiver, which applies it exactly once.
func TestDecisionCallbackRoundTripAppliesOnceAtSource(t *testing.T) {
	pool := testdb.Fresh(t)
	ctx := context.Background()
	if _, err := pool.Exec(ctx, vi.SourceSchema); err != nil {
		t.Fatal(err)
	}
	var mu sync.Mutex
	applied := []vi.DecisionEvent{}
	receiver := &vi.Receiver{DB: pool, Verifier: serviceauth.NewVerifier(serviceauth.Secrets{vi.VerificationService: []byte("cb-secret")}, time.Minute), Source: vi.SourceHauling,
		Applier: vi.ApplierFunc(func(_ context.Context, _ pgx.Tx, e vi.DecisionEvent) error {
			mu.Lock()
			defer mu.Unlock()
			applied = append(applied, e)
			return nil
		})}
	gin.SetMode(gin.TestMode)
	engine := gin.New()
	receiver.Register(engine)
	server := httptest.NewServer(engine)
	defer server.Close()

	c, _, err := providers.Intake(ctx, pool, intake(vi.SourceHauling, vi.SubjectTruckProvider, "tp-1", "s1"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err = decide(t, pool, providers.DecisionInput{CaseID: c.ID, Decision: vi.DecisionRequestMoreInfo, ReasonCode: "INSUFFICIENT_EVIDENCE", ExpectedVersion: 1, DecidedBy: "staff:a", OperationRef: uuid.NewString()}); err != nil {
		t.Fatal(err)
	}
	worker := providers.NewCallbackWorker(pool, map[string]providers.Endpoint{vi.SourceHauling: {BaseURL: server.URL, Secret: []byte("cb-secret")}}, time.Second)
	if err = worker.Process(ctx, "test", 10); err != nil {
		t.Fatal(err)
	}
	var status string
	if err = pool.QueryRow(ctx, `SELECT delivery_status FROM verification_outbox WHERE aggregate_id=$1 AND event_type=$2`, c.ID, providers.CallbackEventType).Scan(&status); err != nil || status != "DELIVERED" {
		t.Fatalf("delivery status %q %v", status, err)
	}
	// A redelivery (lost acknowledgement) is deduplicated by event id.
	if _, err = pool.Exec(ctx, `UPDATE verification_outbox SET delivery_status='PENDING', next_attempt_at=now() WHERE aggregate_id=$1`, c.ID); err != nil {
		t.Fatal(err)
	}
	if err = worker.Process(ctx, "test", 10); err != nil {
		t.Fatal(err)
	}
	if len(applied) != 1 || applied[0].Decision != vi.DecisionRequestMoreInfo || applied[0].SubjectType != vi.SubjectTruckProvider || applied[0].ReasonCode != "INSUFFICIENT_EVIDENCE" {
		t.Fatalf("applied %+v", applied)
	}
	var subjectStatus string
	if err = pool.QueryRow(ctx, `SELECT status FROM verification_subject_decisions WHERE subject_type='TRUCK_PROVIDER' AND subject_id='tp-1'`).Scan(&subjectStatus); err != nil || subjectStatus != vi.StatusMoreInfoRequired {
		t.Fatalf("subject decision %q %v", subjectStatus, err)
	}
}
