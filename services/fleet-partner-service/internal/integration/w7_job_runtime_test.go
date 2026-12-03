package integration_test

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
)

func TestW7JobRuntimePauseAttemptsAndLeaseRecovery(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	queue := jobs.NewQueue(pool)

	paused, err := queue.Enqueue(ctx, pool, jobs.EnqueueRequest{JobType: "w7.paused", Payload: map[string]string{}})
	if err != nil {
		t.Fatal(err)
	}
	action := events.OperatorAction{OperatorService: "admin-backoffice-service", Reason: "incident in downstream"}
	audit := func(ctx context.Context, q database.Querier) error {
		return events.RecordOperatorAudit(ctx, q, action, "job_type.paused", "job_type", "w7.paused", nil)
	}
	if err := queue.SetJobTypePaused(ctx, "w7.paused", true, action.Reason, action.OperatorService, audit); err != nil {
		t.Fatal(err)
	}
	claimed, err := queue.ClaimBatch(ctx, "w", time.Minute, 10)
	if err != nil {
		t.Fatal(err)
	}
	if containsJob(claimed, paused) {
		t.Fatal("a paused job type must not be claimed")
	}
	if err := queue.SetJobTypePaused(ctx, "w7.paused", false, "resolved", action.OperatorService, nil); err != nil {
		t.Fatal(err)
	}
	if claimed, _ = queue.ClaimBatch(ctx, "w", time.Minute, 10); !containsJob(claimed, paused) {
		t.Fatal("a resumed job type must be claimable")
	}

	// A job with no attempts left is never claimed; lease recovery
	// dead-letters an exhausted job instead of handing it out again.
	exhausted, _ := queue.Enqueue(ctx, pool, jobs.EnqueueRequest{JobType: "w7.exhausted", Payload: map[string]string{}, MaxAttempts: 1})
	if claimed, _ = queue.ClaimBatch(ctx, "crashed", time.Millisecond, 10); !containsJob(claimed, exhausted) {
		t.Fatal("first claim must take the job")
	}
	time.Sleep(20 * time.Millisecond)
	recovered, err := queue.RecoverExpiredLeases(ctx)
	if err != nil || recovered < 1 {
		t.Fatalf("recovered=%d err=%v", recovered, err)
	}
	job, _ := queue.Get(ctx, "", exhausted)
	if job.Status != jobs.StatusDeadLettered {
		t.Fatalf("exhausted job after lease expiry = %s, want DEAD_LETTERED", job.Status)
	}
	_, _ = pool.Exec(ctx, `UPDATE fleet_partner_jobs SET status='PENDING', dead_lettered_at=NULL WHERE id=$1`, exhausted)
	if claimed, _ = queue.ClaimBatch(ctx, "w2", time.Minute, 10); containsJob(claimed, exhausted) {
		t.Fatal("a job with attempts >= max_attempts must not be claimed")
	}
	controls, err := queue.JobTypeControls(ctx)
	if err != nil || len(controls) != 1 || controls[0].Paused {
		t.Fatalf("controls = %+v, %v", controls, err)
	}
	var audits int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_platform_operator_audit WHERE target_type='job_type'`).Scan(&audits)
	if audits != 1 {
		t.Fatalf("job type audit rows = %d", audits)
	}
}
