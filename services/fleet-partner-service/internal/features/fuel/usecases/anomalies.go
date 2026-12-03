package usecases

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/fuel/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/eventctx"
)

// FuelAnomalyEvent is the stored name of Section 61
// fuel_transaction.anomaly_detected (fuel_record.* renames to
// fuel_transaction.* on the wire).
const FuelAnomalyEvent = "fuel_record.anomaly_detected.v1"

// AnomalyStore is the persistence port of the sweeper
// (repositories.Repository satisfies it).
type AnomalyStore interface {
	DetectAnomalies(ctx context.Context, q database.Querier, lookbackDays, limit int) ([]repositories.AnomalyFlag, error)
}

// AnomalySweeper runs the Section 62.7 fuel-anomaly rules. It only flags
// records for human review and emits fuel_transaction.anomaly_detected; it
// never changes a fuel record, never deducts and never sanctions.
type AnomalySweeper struct {
	Pool         *pgxpool.Pool
	Repository   AnomalyStore
	Publisher    *events.DomainPublisher
	LookbackDays int
	Batch        int
}

// NewAnomalySweeper wires the sweeper over the pool.
func NewAnomalySweeper(pool *pgxpool.Pool) *AnomalySweeper {
	return &AnomalySweeper{Pool: pool, Repository: repositories.NewRepository(pool),
		Publisher: events.NewDomainPublisher(events.NewOutboxRepository(pool)), LookbackDays: 90, Batch: 500}
}

// Sweep detects and flags anomalies; the flags and their events commit in
// one transaction so an event exists if and only if its flag does.
func (s *AnomalySweeper) Sweep(ctx context.Context) (int, error) {
	ctx = eventctx.WithCause(ctx, eventctx.Cause{ActorType: eventctx.ActorSystem, CausationID: "fuel-anomaly-sweep"})
	created := 0
	err := database.WithinTx(ctx, s.Pool, func(tx pgx.Tx) error {
		flags, err := s.Repository.DetectAnomalies(ctx, tx, s.LookbackDays, s.Batch)
		if err != nil {
			return err
		}
		for _, flag := range flags {
			if err := s.Publisher.Publish(ctx, tx, FuelAnomalyEvent, "fuel_record", flag.FuelRecordID, 1,
				flag.OrganizationID, "", map[string]any{
					"fuelRecordId": flag.FuelRecordID, "assetId": flag.AssetID, "rule": flag.Rule,
					"relatedFuelRecordId": flag.RelatedFuelRecordID, "flagId": flag.ID, "details": flag.Details,
					"reviewOnly": true,
				}); err != nil {
				return err
			}
		}
		created = len(flags)
		return nil
	})
	return created, err
}

// Run sweeps on interval until ctx ends.
func (s *AnomalySweeper) Run(ctx context.Context, interval time.Duration) {
	if interval <= 0 {
		interval = 15 * time.Minute
	}
	_, _ = s.Sweep(ctx)
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			_, _ = s.Sweep(ctx)
		}
	}
}
