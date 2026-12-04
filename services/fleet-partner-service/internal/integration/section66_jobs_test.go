package integration_test

import (
	"context"
	"errors"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// ---------------------------------------------------------------------------
// Section 66 JOB-001..003: durable job leasing, ownership and dead-letter.
// ---------------------------------------------------------------------------

// s66JobRow is the mutable state a lease operation could touch.
type s66JobRow struct {
	Status     string
	Version    int64
	LeaseOwner string
	Attempts   int
	LeaseUntil time.Time
	Heartbeat  time.Time
	LastError  string
}

func readS66Job(t *testing.T, pool *pgxpool.Pool, jobID string) s66JobRow {
	t.Helper()
	var row s66JobRow
	if err := pool.QueryRow(context.Background(), `SELECT status, version, COALESCE(lease_owner,''), attempts,
		COALESCE(lease_expires_at, 'epoch'), COALESCE(heartbeat_at, 'epoch'), COALESCE(last_error_redacted,'')
		FROM fleet_partner_jobs WHERE id=$1`, jobID).Scan(&row.Status, &row.Version, &row.LeaseOwner, &row.Attempts,
		&row.LeaseUntil, &row.Heartbeat, &row.LastError); err != nil {
		t.Fatalf("read job %s: %v", jobID, err)
	}
	return row
}

// s66Worker builds a worker that can claim every pending job in the shared
// test database in one pass, so jobs left behind by other tests never crowd
// the job under test out of the batch.
func s66Worker(queue *jobs.Queue, owner string, metrics *observability.Metrics) *jobs.Worker {
	return &jobs.Worker{Queue: queue, Metrics: metrics, Owner: owner, LeaseDuration: time.Minute,
		HeartbeatInterval: time.Second, BatchSize: 1000}
}

// TestSection66_JOB001_ExpiredLeaseIsRecoveredAndJobCompletesOnce kills a
// worker after it claimed a job (its lease expires without a heartbeat): a
// second worker recovers the lease, runs the handler exactly once and
// completes the job; the crashed worker can no longer complete it, and a
// further pass does not run it again.
func TestSection66_JOB001_ExpiredLeaseIsRecoveredAndJobCompletesOnce(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	queue := jobs.NewQueue(pool)
	org := createOrganization(t, pool, "S66 Lease Org", "RC-S66-JOB1")
	jobType := "s66.lease." + ids.New("t")
	jobID, err := queue.Enqueue(ctx, pool, jobs.EnqueueRequest{OrganizationID: org.ID, JobType: jobType,
		Payload: map[string]string{"organizationId": org.ID}, MaxAttempts: 5})
	if err != nil {
		t.Fatal(err)
	}

	claimed, err := queue.ClaimBatch(ctx, "s66-crashed-worker", time.Millisecond, 1000)
	if err != nil || !containsJob(claimed, jobID) {
		t.Fatalf("crashed worker claim: %v", err)
	}
	time.Sleep(50 * time.Millisecond) // the worker dies; no heartbeat renews the lease

	var runs atomic.Int32
	recovery := s66Worker(queue, "s66-recovery-worker", observability.NewMetrics())
	recovery.Register(jobType, func(ctx context.Context, job jobs.Job) error {
		runs.Add(1)
		return nil
	})
	recovery.RunOnce(ctx)
	if got := runs.Load(); got != 1 {
		t.Fatalf("handler runs after recovery = %d, want 1", got)
	}
	if row := readS66Job(t, pool, jobID); row.Status != jobs.StatusSucceeded || row.LeaseOwner != "" {
		t.Fatalf("recovered job = %+v, want SUCCEEDED with no lease", row)
	}
	if err := queue.Complete(ctx, "s66-crashed-worker", jobID); !errors.Is(err, jobs.ErrNotLeaseOwner) {
		t.Fatalf("crashed worker completion = %v, want ErrNotLeaseOwner", err)
	}
	recovery.RunOnce(ctx)
	if got := runs.Load(); got != 1 {
		t.Fatalf("handler runs after a further pass = %d, want still 1", got)
	}
	if got := countRows(t, pool, `SELECT count(*) FROM fleet_partner_job_attempts WHERE job_id=$1 AND status=$2`,
		jobID, jobs.StatusSucceeded); got != 1 {
		t.Fatalf("succeeded attempts = %d, want 1", got)
	}
}

// TestSection66_JOB002_NonOwnerHeartbeatAndCompletionChangeNothing has a
// non-owner heartbeat, complete, fail and dead-letter a leased job: every call
// is refused and the job row is byte-for-byte unchanged.
func TestSection66_JOB002_NonOwnerHeartbeatAndCompletionChangeNothing(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	queue := jobs.NewQueue(pool)
	org := createOrganization(t, pool, "S66 Ownership Org", "RC-S66-JOB2")
	jobID, err := queue.Enqueue(ctx, pool, jobs.EnqueueRequest{OrganizationID: org.ID, JobType: "s66.ownership." + ids.New("t"),
		Payload: map[string]string{"organizationId": org.ID}, MaxAttempts: 3})
	if err != nil {
		t.Fatal(err)
	}
	claimed, err := queue.ClaimBatch(ctx, "s66-owner", time.Minute, 1000)
	if err != nil || !containsJob(claimed, jobID) {
		t.Fatalf("owner claim: %v", err)
	}
	if err := queue.MarkRunning(ctx, "s66-owner", jobID); err != nil {
		t.Fatal(err)
	}
	before := readS66Job(t, pool, jobID)

	if err := queue.Heartbeat(ctx, "s66-intruder", jobID, time.Hour); !errors.Is(err, jobs.ErrNotLeaseOwner) {
		t.Fatalf("intruder heartbeat = %v", err)
	}
	if err := queue.Complete(ctx, "s66-intruder", jobID); !errors.Is(err, jobs.ErrNotLeaseOwner) {
		t.Fatalf("intruder complete = %v", err)
	}
	if err := queue.Fail(ctx, "s66-intruder", jobID, errors.New("intruder failure")); !errors.Is(err, jobs.ErrNotLeaseOwner) {
		t.Fatalf("intruder fail = %v", err)
	}
	if err := queue.DeadLetter(ctx, "s66-intruder", jobID, "intruder"); !errors.Is(err, jobs.ErrNotLeaseOwner) {
		t.Fatalf("intruder dead-letter = %v", err)
	}
	if err := queue.MarkRunning(ctx, "s66-intruder", jobID); !errors.Is(err, jobs.ErrNotLeaseOwner) {
		t.Fatalf("intruder mark running = %v", err)
	}

	after := readS66Job(t, pool, jobID)
	if after != before {
		t.Fatalf("non-owner calls changed the job:\nbefore %+v\nafter  %+v", before, after)
	}
	if err := queue.Complete(ctx, "s66-owner", jobID); err != nil {
		t.Fatalf("owner completion: %v", err)
	}
}

// TestSection66_JOB003_PermanentFailureDeadLettersWithRedactedErrorAndAlert
// fails a job on every attempt with an error carrying credentials: once
// max_attempts is reached it is DEAD_LETTERED, the stored error (job row,
// attempt history and dead-letter register) is redacted, and the dead-letter
// alert counter and backlog gauge fire.
func TestSection66_JOB003_PermanentFailureDeadLettersWithRedactedErrorAndAlert(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	queue := jobs.NewQueue(pool)
	org := createOrganization(t, pool, "S66 Dead Letter Org", "RC-S66-JOB3")
	jobType := "s66.deadletter." + ids.New("t")
	const maxAttempts = 3
	jobID, err := queue.Enqueue(ctx, pool, jobs.EnqueueRequest{OrganizationID: org.ID, JobType: jobType,
		Payload: map[string]string{"organizationId": org.ID}, MaxAttempts: maxAttempts})
	if err != nil {
		t.Fatal(err)
	}
	secrets := []string{"hunter2pw", "tok_live_abc123", "eyJhbGciOiJIUzI1NiJ9.s66", "sk_s66_key"}
	metrics := observability.NewMetrics()
	worker := s66Worker(queue, "s66-dlq-worker", metrics)
	var runs atomic.Int32
	worker.Register(jobType, func(ctx context.Context, job jobs.Job) error {
		runs.Add(1)
		return errors.New("upstream rejected: postgres://fleet:" + secrets[0] + "@db.internal/fleet token=" + secrets[1] +
			" Authorization: Bearer " + secrets[2] + " api_key=\"" + secrets[3] + "\"")
	})

	for attempt := 1; attempt <= maxAttempts; attempt++ {
		worker.RunOnce(ctx)
		row := readS66Job(t, pool, jobID)
		if attempt < maxAttempts {
			if row.Status != jobs.StatusRetryScheduled {
				t.Fatalf("after attempt %d status = %s, want RETRY_SCHEDULED", attempt, row.Status)
			}
			if _, err := pool.Exec(ctx, `UPDATE fleet_partner_jobs SET scheduled_at=now(), next_attempt_at=now() WHERE id=$1`, jobID); err != nil {
				t.Fatal(err)
			}
		}
	}
	if got := runs.Load(); got != maxAttempts {
		t.Fatalf("handler runs = %d, want %d", got, maxAttempts)
	}
	row := readS66Job(t, pool, jobID)
	if row.Status != jobs.StatusDeadLettered || row.Attempts != maxAttempts {
		t.Fatalf("job = %+v, want DEAD_LETTERED after %d attempts", row, maxAttempts)
	}
	worker.RunOnce(ctx)
	if got := runs.Load(); got != maxAttempts {
		t.Fatal("a dead-lettered job was run again")
	}

	var registerError string
	if err := pool.QueryRow(ctx, `SELECT error_code FROM fleet_partner_dead_letter_messages
		WHERE source_type='JOB' AND source_id=$1 AND resolved_at IS NULL`, jobID).Scan(&registerError); err != nil {
		t.Fatalf("dead-letter register entry: %v", err)
	}
	rows, err := pool.Query(ctx, `SELECT COALESCE(error_redacted,'') FROM fleet_partner_job_attempts WHERE job_id=$1`, jobID)
	if err != nil {
		t.Fatal(err)
	}
	stored := []string{row.LastError, registerError}
	for rows.Next() {
		var text string
		if err := rows.Scan(&text); err != nil {
			t.Fatal(err)
		}
		stored = append(stored, text)
	}
	rows.Close()
	if len(stored) != 2+maxAttempts {
		t.Fatalf("stored error texts = %d, want %d", len(stored), 2+maxAttempts)
	}
	for _, text := range stored {
		if !strings.Contains(text, "upstream rejected") || !strings.Contains(text, "[REDACTED]") {
			t.Fatalf("stored error lost its safe context or was not redacted: %q", text)
		}
		for _, secret := range secrets {
			if strings.Contains(text, secret) {
				t.Fatalf("stored error leaks %q: %q", secret, text)
			}
		}
	}

	if got := metrics.CounterValue("fleet_partner_job_dead_lettered_total", map[string]string{"jobType": jobType}); got != 1 {
		t.Fatalf("dead-letter alert counter = %v, want 1", got)
	}
	if backlog, err := queue.DeadLetterCount(ctx); err != nil || backlog < 1 {
		t.Fatalf("dead-letter backlog = %d, %v; want >= 1", backlog, err)
	}
}
