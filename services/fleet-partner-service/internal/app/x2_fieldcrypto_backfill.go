package app

import (
	"context"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/sealedcolumns"
	"cosmicforge/logistics/shared/go/logging"
)

// RunFieldEncryptionBackfill seals every field-encrypted column once: the
// W5 targets, the X2 contact columns (filling their blind indexes) and the
// X2 coordinate pairs. It is idempotent and resumable, and a concurrent
// writer always wins (a row is rewritten only if it still holds what was
// read), so several replicas may run it at once.
func RunFieldEncryptionBackfill(ctx context.Context, pool *pgxpool.Pool, envelope *fieldcrypto.Envelope, cfg config.Config, batch int) (map[string]fieldcrypto.BackfillResult, error) {
	results, err := fieldcrypto.BackfillAll(ctx, pool, envelope, append(FieldEncryptionTargets(cfg), sealedcolumns.Targets()...), batch)
	if err != nil {
		return results, err
	}
	pairs, err := fieldcrypto.BackfillCoordinatesAll(ctx, pool, envelope, sealedcolumns.CoordinateTargets(), batch)
	for k, v := range pairs {
		results[k] = v
	}
	return results, err
}

// StartFieldEncryptionBackfill runs the sealing backfill inside the service
// (a migration cannot reach the key service): once at start and then every
// FIELD_ENCRYPTION_BACKFILL_INTERVAL, until no legacy plaintext is left.
// Without a configured envelope it does nothing; readers accept legacy
// plaintext rows until the backfill reaches them.
func StartFieldEncryptionBackfill(ctx context.Context, cfg config.Config, pool *pgxpool.Pool, workers *sync.WaitGroup) {
	if !cfg.FieldEncryptionBackfillEnabled {
		return
	}
	workers.Add(1)
	go func() {
		defer workers.Done()
		ticker := time.NewTicker(cfg.FieldEncryptionBackfillInterval)
		defer ticker.Stop()
		for {
			if envelope := fieldcrypto.Default(); envelope != nil {
				results, err := RunFieldEncryptionBackfill(ctx, pool, envelope, cfg, 200)
				sealed := 0
				for _, r := range results {
					sealed += r.Sealed
				}
				if err != nil {
					logging.Error("fieldcrypto", "sealing backfill: %v", err)
				} else if sealed > 0 {
					logging.Notice("fieldcrypto", "sealing backfill sealed %d value(s)", sealed)
				}
			}
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
			}
		}
	}()
}
