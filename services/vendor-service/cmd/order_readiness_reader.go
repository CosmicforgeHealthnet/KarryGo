package main

import (
	"context"
	"errors"
	"time"

	readiness "cosmicforge/logistics/services/vendor-service/internal/features/fulfilment_readiness"
	"github.com/jackc/pgx/v5/pgxpool"
)

// The order's ordinary Ready action is authoritative even when the optional
// detailed preparation screen has never been used. Use that persisted fact
// for scheduling; preserve explicit blocked/delayed readiness decisions.
type orderReadinessReader struct {
	pool      *pgxpool.Pool
	readiness interface {
		Read(context.Context, string) (readiness.Readiness, error)
	}
}

func (r orderReadinessReader) Read(ctx context.Context, id string) (readiness.Readiness, error) {
	current, err := r.readiness.Read(ctx, id)
	if err != nil && !errors.Is(err, readiness.ErrNotFound) {
		return current, err
	}
	if err == nil && current.State != readiness.StateNotStarted {
		return current, nil
	}
	var status string
	var changed time.Time
	if readErr := r.pool.QueryRow(ctx, `SELECT status,updated_at FROM commerce_vendor_orders WHERE id=$1`, id).Scan(&status, &changed); readErr != nil {
		return current, readErr
	}
	return readyOrderForScheduling(current, status, changed), nil
}

func readyOrderForScheduling(current readiness.Readiness, status string, changed time.Time) readiness.Readiness {
	if current.State != "" && current.State != readiness.StateNotStarted {
		return current
	}
	if status != "READY" && status != "READY_FOR_PICKUP" {
		return current
	}
	current.State = readiness.StateReady
	current.PredictedReadyStart, current.PredictedReadyEnd = &changed, &changed
	current.ActualReadyAt, current.LastSignalAt = &changed, &changed
	current.Source = readiness.SourceSystem
	current.ConfidenceBand = readiness.ConfidenceHigh
	return current
}
