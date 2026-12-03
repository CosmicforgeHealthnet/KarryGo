// Package snapshots implements the Section 62.12 analytics-snapshot durable
// job: hourly, daily and monthly per-organization operational metrics,
// stored immutably with the model version that computed them.
package snapshots

import (
	"context"
	"encoding/json"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// JobType is the durable job type of one snapshot.
const JobType = "SECTION62_ANALYTICS_SNAPSHOT"

// ModelVersion identifies the metric definitions below. Bump it when a
// metric's meaning changes; old snapshots stay as they were computed.
const ModelVersion = "fleet-ops-metrics-v1"

// Granularities supported by the job.
const (
	Hourly  = "HOURLY"
	Daily   = "DAILY"
	Monthly = "MONTHLY"
)

// Period returns the last COMPLETE period of a granularity before now (UTC).
func Period(granularity string, now time.Time) (time.Time, time.Time, error) {
	now = now.UTC()
	switch granularity {
	case Hourly:
		end := now.Truncate(time.Hour)
		return end.Add(-time.Hour), end, nil
	case Daily:
		end := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
		return end.AddDate(0, 0, -1), end, nil
	case Monthly:
		end := time.Date(now.Year(), now.Month(), 1, 0, 0, 0, 0, time.UTC)
		return end.AddDate(0, -1, 0), end, nil
	}
	return time.Time{}, time.Time{}, fmt.Errorf("snapshots: unknown granularity %q", granularity)
}

// Service schedules and computes snapshots.
type Service struct {
	Pool  *pgxpool.Pool
	Queue *jobs.Queue
	Now   func() time.Time
}

// New builds the service.
func New(pool *pgxpool.Pool) *Service {
	return &Service{Pool: pool, Queue: jobs.NewQueue(pool), Now: time.Now}
}

type payload struct {
	OrganizationID string    `json:"organizationId"`
	Granularity    string    `json:"granularity"`
	PeriodStart    time.Time `json:"periodStart"`
	PeriodEnd      time.Time `json:"periodEnd"`
	ModelVersion   string    `json:"modelVersion"`
}

// Schedule enqueues the last complete hourly, daily and monthly snapshot of
// every active organization; the dedupe key (granularity:period:model) makes
// repeated scheduling a no-op.
func (s *Service) Schedule(ctx context.Context) (int, error) {
	rows, err := s.Pool.Query(ctx, `SELECT id FROM fleet_partner_organizations WHERE status='ACTIVE' ORDER BY id`)
	if err != nil {
		return 0, err
	}
	var orgs []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return 0, err
		}
		orgs = append(orgs, id)
	}
	rows.Close()
	queued := 0
	for _, org := range orgs {
		for _, granularity := range []string{Hourly, Daily, Monthly} {
			start, end, err := Period(granularity, s.Now())
			if err != nil {
				return queued, err
			}
			key := granularity + ":" + start.Format(time.RFC3339) + ":" + ModelVersion
			var exists bool
			if err := s.Pool.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM fleet_partner_analytics_snapshots
				WHERE organization_id=$1 AND granularity=$2 AND period_start=$3 AND model_version=$4)`, org, granularity, start, ModelVersion).Scan(&exists); err != nil {
				return queued, err
			}
			if exists {
				continue
			}
			if _, err := s.Queue.Enqueue(ctx, s.Pool, jobs.EnqueueRequest{OrganizationID: org, JobType: JobType, DedupeKey: key,
				Payload:     payload{OrganizationID: org, Granularity: granularity, PeriodStart: start, PeriodEnd: end, ModelVersion: ModelVersion},
				MaxAttempts: 5}); err != nil {
				return queued, err
			}
			queued++
		}
	}
	return queued, nil
}

// HandleJob computes and stores one snapshot (idempotent: a snapshot that
// already exists is left untouched).
func (s *Service) HandleJob(ctx context.Context, job jobs.Job) error {
	var p payload
	if err := json.Unmarshal(job.Payload, &p); err != nil {
		return err
	}
	if p.OrganizationID != job.OrganizationID {
		return jobs.ErrTenantMismatch
	}
	if p.ModelVersion != ModelVersion {
		// A job queued under an older model version is computed by that
		// version's code only; this binary cannot honour it.
		return &jobs.ClassifiedError{Class: jobs.ErrorClassPermanent, Code: "model_version_not_served",
			SafeMessage: "snapshot model version is not served by this binary", Err: fmt.Errorf("snapshots: model version %s", p.ModelVersion)}
	}
	return database.WithinTx(ctx, s.Pool, func(tx pgx.Tx) error {
		metrics, err := compute(ctx, tx, p.OrganizationID, p.PeriodStart, p.PeriodEnd)
		if err != nil {
			return err
		}
		raw, err := json.Marshal(metrics)
		if err != nil {
			return err
		}
		_, err = tx.Exec(ctx, `INSERT INTO fleet_partner_analytics_snapshots
			(id, organization_id, granularity, period_start, period_end, model_version, metrics)
			VALUES ($1,$2,$3,$4,$5,$6,$7) ON CONFLICT (organization_id, granularity, period_start, model_version) DO NOTHING`,
			ids.New("ans"), p.OrganizationID, p.Granularity, p.PeriodStart, p.PeriodEnd, p.ModelVersion, raw)
		return err
	})
}

// compute evaluates the ModelVersion metric set for [start, end).
func compute(ctx context.Context, q database.Querier, org string, start, end time.Time) (map[string]any, error) {
	out := map[string]any{"modelVersion": ModelVersion}
	var shipments, assignmentsCreated, assignmentsCompleted, invoicesIssued int64
	var fuelQuantity float64
	if err := q.QueryRow(ctx, `SELECT
		(SELECT count(*) FROM fleet_partner_shipments WHERE organization_id=$1 AND created_at>=$2 AND created_at<$3),
		(SELECT count(*) FROM fleet_partner_provider_assignments WHERE organization_id=$1 AND created_at>=$2 AND created_at<$3),
		(SELECT count(*) FROM fleet_partner_provider_assignments WHERE organization_id=$1 AND status='COMPLETED' AND updated_at>=$2 AND updated_at<$3),
		(SELECT count(*) FROM fleet_partner_invoices WHERE organization_id=$1 AND issued_at>=$2 AND issued_at<$3),
		(SELECT COALESCE(sum(quantity),0)::float8 FROM fleet_partner_fuel_records WHERE organization_id=$1 AND recorded_at>=$2 AND recorded_at<$3)`,
		org, start, end).Scan(&shipments, &assignmentsCreated, &assignmentsCompleted, &invoicesIssued, &fuelQuantity); err != nil {
		return nil, err
	}
	out["shipmentsCreated"] = shipments
	out["assignmentsCreated"] = assignmentsCreated
	out["assignmentsCompleted"] = assignmentsCompleted
	out["invoicesIssued"] = invoicesIssued
	out["fuelQuantity"] = fuelQuantity
	rows, err := q.Query(ctx, `SELECT currency, sum(total_minor)::bigint FROM fleet_partner_invoices
		WHERE organization_id=$1 AND issued_at>=$2 AND issued_at<$3 GROUP BY currency ORDER BY currency`, org, start, end)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	issued := map[string]int64{}
	for rows.Next() {
		var currency string
		var total int64
		if err := rows.Scan(&currency, &total); err != nil {
			return nil, err
		}
		issued[currency] = total
	}
	out["invoicedMinorByCurrency"] = issued
	return out, rows.Err()
}
