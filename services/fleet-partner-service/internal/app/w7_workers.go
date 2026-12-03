package app

import (
	"context"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/analytics/snapshots"
	fuelusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/fuel/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

// StartW7Workers starts the Sections 60-62 workers added by W7 on both the
// API binary's in-process path and the dedicated worker binary, so the two
// deployment shapes cannot drift apart.
func StartW7Workers(ctx context.Context, cfg config.Config, pool *pgxpool.Pool, components *Components,
	queue *jobs.Queue, jobWorker *jobs.Worker, metrics *observability.Metrics, workers *sync.WaitGroup,
	subs []events.Subscription) {
	StartEventDelivery(ctx, cfg, pool, metrics, workers, subs)
	if cfg.AnalyticsSnapshotWorkerEnabled && jobWorker != nil {
		snapshotService := snapshots.New(pool)
		jobWorker.Register(snapshots.JobType, snapshotService.HandleJob)
		workers.Add(1)
		go func() {
			defer workers.Done()
			ticker := time.NewTicker(10 * time.Minute)
			defer ticker.Stop()
			for {
				_, _ = snapshotService.Schedule(ctx)
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
				}
			}
		}()
	}
	if cfg.FuelAnomalyWorkerEnabled {
		sweeper := fuelusecases.NewAnomalySweeper(pool)
		workers.Add(1)
		go func() { defer workers.Done(); sweeper.Run(ctx, cfg.FuelAnomalyInterval) }()
	}
}
