package app

import (
	"context"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/logging"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	mktusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/marketplace/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
)

// MarketplaceCommandReconcileJobType is the durable job that reads back
// marketplace inline calls whose outcome is unknown (reservation, execution
// creation, trip cancellation) with their original idempotency keys.
// Operators can pause it like any other job type.
const MarketplaceCommandReconcileJobType = "MARKETPLACE_COMMAND_RECONCILE"

// RegisterMarketplaceCommandReconciliation attaches the read-back handler to
// the durable job worker. The job lease, retries, dead-lettering, per-type
// pause and job metrics come from the job queue; the claimed command rows
// carry their own lease (see CommandRepository.ClaimDue).
func RegisterMarketplaceCommandReconciliation(worker *jobs.Worker, service *mktusecases.Service,
	batch int, lease time.Duration, metrics *observability.Metrics) {
	if worker == nil || service == nil {
		return
	}
	if batch <= 0 {
		batch = 25
	}
	worker.Register(MarketplaceCommandReconcileJobType, func(ctx context.Context, _ jobs.Job) error {
		resolved, err := service.ReconcileCommandsLeased(ctx, batch, lease)
		if metrics != nil && resolved > 0 {
			metrics.IncCounter("fleet_partner_marketplace_commands_reconciled_total", nil, float64(resolved))
		}
		return err
	})
}

// EnqueueMarketplaceCommandReconciliation queues one read-back pass for the
// interval bucket containing now. The dedupe key makes every process that
// ticks in the same bucket share one job.
func EnqueueMarketplaceCommandReconciliation(ctx context.Context, queue *jobs.Queue, pool *pgxpool.Pool,
	now time.Time, interval time.Duration) error {
	if interval <= 0 {
		interval = 30 * time.Second
	}
	_, err := queue.Enqueue(ctx, pool, jobs.EnqueueRequest{
		JobType:   MarketplaceCommandReconcileJobType,
		DedupeKey: "marketplace-command-reconcile:" + now.UTC().Truncate(interval).Format("20060102T150405"),
		Payload:   map[string]string{},
	})
	return err
}

// StartMarketplaceCommandReconciliation schedules the marketplace command
// read-back. It runs with the marketplace reconciliation flag
// (FLEET_MARKETPLACE_RECONCILIATION_ENABLED), its interval, batch size and
// lease, and stops under the global integration kill switch because every
// pass calls the source services. Called from both binaries.
func StartMarketplaceCommandReconciliation(ctx context.Context, cfg config.Config, pool *pgxpool.Pool,
	queue *jobs.Queue, worker *jobs.Worker, metrics *observability.Metrics, wg *sync.WaitGroup) {
	if worker == nil || queue == nil {
		return
	}
	if !cfg.MarketplaceReconciliationEnabled {
		logging.Notice(config.ServiceName,
			"marketplace command read-back disabled by FLEET_MARKETPLACE_RECONCILIATION_ENABLED")
		return
	}
	if cfg.IntegrationsKillSwitch {
		logging.Notice(config.ServiceName, "marketplace command read-back stopped by global integration kill switch")
		return
	}
	service := BuildMarketplaceService(cfg, pool, metrics)
	RegisterMarketplaceCommandReconciliation(worker, service, cfg.MarketplaceReconcileBatchSize, cfg.MarketplaceReconcileLease, metrics)
	interval := cfg.MarketplaceReconcileInterval
	if interval <= 0 {
		interval = 30 * time.Second
	}
	wg.Add(1)
	go func() {
		defer wg.Done()
		logging.Success(config.ServiceName, "marketplace command read-back scheduled")
		enqueue := func() {
			if err := EnqueueMarketplaceCommandReconciliation(ctx, queue, pool, time.Now(), interval); err != nil && ctx.Err() == nil {
				logging.Notice(config.ServiceName, "marketplace command read-back enqueue error: %v", err)
			}
		}
		enqueue()
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				enqueue()
			}
		}
	}()
}
