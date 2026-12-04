package integration_test

import (
	"context"
	"sync"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/app"
	mktmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/models"
	mktrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platformclients"
)

// readBackContract answers execution read-back for one idempotency key: the
// trip exists at the source (the original create response was lost).
type readBackContract struct {
	platformclients.ExecutionContract
	mu    sync.Mutex
	key   string
	reads int
}

func (c *readBackContract) Configured() bool        { return true }
func (c *readBackContract) ServiceCategory() string { return platformclients.CategoryDispatch }
func (c *readBackContract) ReadExecutionOutcome(_ context.Context, _ platformclients.CallMeta, _ string,
	idempotencyKey string) (platformclients.ExecutionOutcome, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if idempotencyKey == c.key {
		c.reads++
		return platformclients.ExecutionOutcome{Status: platformclients.ExecutionCreatedStatus, TripID: "trip-x6-readback"}, nil
	}
	return platformclients.ExecutionOutcome{Status: platformclients.ExecutionRejectedStatus, RejectionCode: "execution_not_found"}, nil
}

func (c *readBackContract) count() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.reads
}

// TestX6MarketplaceCommandReadBackIsScheduledAndResolvesOnce proves the
// marketplace inline-call read-back runs as a durable job: a stuck
// UNKNOWN_OUTCOME execution command is read back with its original
// idempotency key and resolved exactly once, however many times the job is
// enqueued or the worker runs; a paused job type is not run; and a claimed
// command is leased so a second reconciler cannot read it back meanwhile.
func TestX6MarketplaceCommandReadBackIsScheduledAndResolvesOnce(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "Command Readback X6", "RC-X6-READBACK")
	key := "x6-exec-" + ids.New("k")
	contract := &readBackContract{key: key}
	service := newTripCancelService(pool, contract)

	seed := func(idem string) string {
		t.Helper()
		id := ids.New("cmd")
		if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_marketplace_command_operations
			(id, organization_id, operation_type, source_service, source_request_id, idempotency_key, request_fingerprint,
			 status, attempts, next_attempt_at, version, created_at, updated_at)
			VALUES ($1, $2, $3, $4, 'req-x6-readback', $5, 'fp', $6, 1, now() - interval '1 minute', 1, now() - interval '5 minutes', now() - interval '5 minutes')`,
			id, org.ID, mktmodels.CommandCreateExecution, platformclients.CategoryDispatch, idem, mktmodels.CommandUnknownOutcome); err != nil {
			t.Fatal(err)
		}
		return id
	}
	commandID := seed(key)

	queue := jobs.NewQueue(pool)
	worker := &jobs.Worker{Queue: queue, Metrics: observability.NewMetrics(), Owner: "x6-readback-worker",
		LeaseDuration: time.Minute, HeartbeatInterval: time.Second, BatchSize: 1000}
	app.RegisterMarketplaceCommandReconciliation(worker, service, 1000, time.Minute, observability.NewMetrics())

	// Paused: the job queues but is not run.
	if err := queue.SetJobTypePaused(ctx, app.MarketplaceCommandReconcileJobType, true, "x6 test", "x6", nil); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = queue.SetJobTypePaused(context.Background(), app.MarketplaceCommandReconcileJobType, false, "x6 test", "x6", nil)
	})
	bucket := time.Now().Add(-time.Hour)
	if err := app.EnqueueMarketplaceCommandReconciliation(ctx, queue, pool, bucket, time.Minute); err != nil {
		t.Fatal(err)
	}
	worker.RunOnce(ctx)
	if n := contract.count(); n != 0 {
		t.Fatalf("paused job type read back %d times", n)
	}

	// Resumed: the same bucket enqueued again is one job; it resolves the
	// command once.
	if err := queue.SetJobTypePaused(ctx, app.MarketplaceCommandReconcileJobType, false, "x6 test", "x6", nil); err != nil {
		t.Fatal(err)
	}
	if err := app.EnqueueMarketplaceCommandReconciliation(ctx, queue, pool, bucket, time.Minute); err != nil {
		t.Fatal(err)
	}
	var jobsInBucket int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_jobs WHERE job_type=$1 AND dedupe_key=$2`,
		app.MarketplaceCommandReconcileJobType, "marketplace-command-reconcile:"+bucket.UTC().Truncate(time.Minute).Format("20060102T150405")).Scan(&jobsInBucket); err != nil {
		t.Fatal(err)
	}
	if jobsInBucket != 1 {
		t.Fatalf("jobs in one bucket = %d, want 1", jobsInBucket)
	}
	for i := 0; i < 3; i++ {
		worker.RunOnce(ctx)
	}
	// A later pass (new bucket) finds nothing left to read back.
	if err := app.EnqueueMarketplaceCommandReconciliation(ctx, queue, pool, time.Now(), time.Minute); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 3; i++ {
		worker.RunOnce(ctx)
	}
	if n := contract.count(); n != 1 {
		t.Fatalf("read-backs = %d, want exactly 1", n)
	}
	var status, reference string
	if err := pool.QueryRow(ctx, `SELECT status, COALESCE(external_reference,'') FROM fleet_partner_marketplace_command_operations WHERE id=$1`,
		commandID).Scan(&status, &reference); err != nil {
		t.Fatal(err)
	}
	if status != mktmodels.CommandConfirmed || reference != "trip-x6-readback" {
		t.Fatalf("command = %s/%s, want CONFIRMED/trip-x6-readback", status, reference)
	}
	var unfinished int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_jobs WHERE job_type=$1 AND status <> $2`,
		app.MarketplaceCommandReconcileJobType, jobs.StatusSucceeded).Scan(&unfinished)
	if unfinished != 0 {
		t.Fatalf("%d read-back jobs did not succeed", unfinished)
	}

	// Lease: once claimed, a second reconciler cannot claim the command.
	leased := seed("x6-exec-lease-" + ids.New("k"))
	commands := mktrepos.NewCommandRepository(pool)
	claimOnce := func() bool {
		t.Helper()
		claimed, err := commands.ClaimDue(ctx, pool, 1000, time.Minute)
		if err != nil {
			t.Fatal(err)
		}
		for _, op := range claimed {
			if op.ID == leased {
				return true
			}
		}
		return false
	}
	if !claimOnce() {
		t.Fatal("first claim did not lease the command")
	}
	if claimOnce() {
		t.Fatal("a leased command was claimed again")
	}

	// An inline call still in flight (fresh PENDING) is not read back.
	fresh := ids.New("cmd")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_marketplace_command_operations
		(id, organization_id, operation_type, source_service, source_request_id, idempotency_key, request_fingerprint,
		 status, attempts, version, created_at, updated_at)
		VALUES ($1, $2, $3, $4, 'req-x6-fresh', $5, 'fp', 'PENDING', 0, 1, now(), now())`,
		fresh, org.ID, mktmodels.CommandCreateExecution, platformclients.CategoryDispatch, "x6-exec-fresh-"+ids.New("k")); err != nil {
		t.Fatal(err)
	}
	claimed, err := commands.ClaimDue(ctx, pool, 1000, time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	for _, op := range claimed {
		if op.ID == fresh {
			t.Fatal("an in-flight PENDING command was claimed")
		}
	}
}
