package integration_test

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/analytics/snapshots"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

func TestW7AnalyticsSnapshotJobsHourlyDailyMonthlyWithModelVersion(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()
	org := createOrganization(t, pool, "W7 Snapshot Co", "RC-W7-SNAP")
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_organizations SET status='ACTIVE' WHERE id=$1`, org.ID); err != nil {
		t.Fatal(err)
	}
	service := snapshots.New(pool)
	queued, err := service.Schedule(ctx)
	if err != nil || queued < 3 {
		t.Fatalf("queued=%d err=%v", queued, err)
	}
	if again, _ := service.Schedule(ctx); again != 0 {
		var active int
		_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_jobs WHERE job_type=$1 AND organization_id=$2`, snapshots.JobType, org.ID).Scan(&active)
		if active != 3 {
			t.Fatalf("rescheduling must not duplicate jobs: %d", active)
		}
	}
	worker := &jobs.Worker{Queue: service.Queue, Metrics: observability.NewMetrics(), Owner: "w7-snap", LeaseDuration: time.Minute,
		HeartbeatInterval: 10 * time.Second, PollInterval: time.Hour, BatchSize: 50}
	worker.Register(snapshots.JobType, service.HandleJob)
	worker.RunOnce(ctx)
	var count int
	_ = pool.QueryRow(ctx, `SELECT count(DISTINCT granularity) FROM fleet_partner_analytics_snapshots WHERE organization_id=$1 AND model_version=$2 AND metrics ? 'shipmentsCreated'`,
		org.ID, snapshots.ModelVersion).Scan(&count)
	if count != 3 {
		t.Fatalf("snapshot granularities stored = %d, want 3", count)
	}
	if again, _ := service.Schedule(ctx); again != 0 {
		t.Fatalf("existing snapshots must not be rescheduled: %d", again)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_analytics_snapshots SET metrics='{}' WHERE organization_id=$1`, org.ID); err == nil {
		t.Fatal("snapshots must be immutable")
	}
}
