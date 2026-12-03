package observability

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	platform "cosmicforge/logistics/shared/go/observability"
)

// Durable gauge families (Section 65.3).
//
// Backlogs, lags, freshness and reconciliation state live in PostgreSQL, so
// the authoritative number is whatever the database says now, not what one
// process happened to count. These families are recomputed from the
// database on an interval and each one is replaced atomically, so a drained
// backlog disappears instead of reporting its last value forever.
//
// Every label is a bounded category (event family, consumer name, job type,
// status, currency, projection type) -- never an organization, provider or
// resource identifier. platform.GaugeQuery.Validate refuses an
// identifier-shaped label key.

// eventFamily is the first two dot segments of an event type, for example
// "organization.assignment" from "organization.assignment.accepted.v1".
const eventFamily = `split_part(event_type, '.', 1) || '.' || split_part(event_type, '.', 2)`

// DurableGaugeQueries returns every database-derived gauge family.
func DurableGaugeQueries() []platform.GaugeQuery {
	return []platform.GaugeQuery{
		// Outbox (event transport) by event family.
		{Name: "fleet_partner_outbox_pending_by_family", Labels: []string{"event_family"}, SQL: `
			SELECT ` + eventFamily + `, count(*)::float8
			FROM fleet_partner_outbox WHERE status = 'PENDING' GROUP BY 1`},
		{Name: "fleet_partner_outbox_oldest_pending_age_by_family_seconds", Labels: []string{"event_family"}, SQL: `
			SELECT ` + eventFamily + `, EXTRACT(EPOCH FROM now() - min(created_at))::float8
			FROM fleet_partner_outbox WHERE status = 'PENDING' GROUP BY 1`},
		{Name: "fleet_partner_outbox_dead_lettered_by_family", Labels: []string{"event_family"}, SQL: `
			SELECT ` + eventFamily + `, count(*)::float8
			FROM fleet_partner_outbox WHERE status = 'DEAD_LETTERED' GROUP BY 1`},
		{Name: "fleet_partner_outbox_expired_leases", SQL: `
			SELECT count(*)::float8 FROM fleet_partner_outbox
			WHERE status = 'PENDING' AND lease_owner IS NOT NULL AND lease_expires_at < now()`},

		// Inbox (event consumption) lag by consumer, and source-version gaps.
		{Name: "fleet_partner_inbox_unprocessed", Labels: []string{"consumer", "status"}, SQL: `
			SELECT consumer_name, status, count(*)::float8
			FROM fleet_partner_inbox WHERE status <> 'PROCESSED' GROUP BY 1, 2`},
		{Name: "fleet_partner_inbox_oldest_unprocessed_age_seconds", Labels: []string{"consumer"}, SQL: `
			SELECT consumer_name, EXTRACT(EPOCH FROM now() - min(received_at))::float8
			FROM fleet_partner_inbox WHERE status <> 'PROCESSED' GROUP BY 1`},
		{Name: "fleet_partner_inbox_open_gaps", Labels: []string{"source", "aggregate_type"}, SQL: `
			SELECT source_service, aggregate_type, count(*)::float8
			FROM fleet_partner_projection_gaps WHERE status = 'OPEN' GROUP BY 1, 2`},
		{Name: "fleet_partner_sync_projection_gaps", Labels: []string{"source", "projection_type", "state"}, SQL: `
			SELECT source_service, projection_type, gap_conflict_state, count(*)::float8
			FROM fleet_partner_synchronization_projections
			WHERE gap_conflict_state <> 'CURRENT' GROUP BY 1, 2, 3`},
		{Name: "fleet_partner_sync_dead_letters", Labels: []string{"source"}, SQL: `
			SELECT source_service, count(*)::float8
			FROM fleet_partner_synchronization_dead_letters WHERE status = 'OPEN' GROUP BY 1`},

		// Durable jobs by type and status.
		{Name: "fleet_partner_jobs_by_type", Labels: []string{"job_type", "status"}, SQL: `
			SELECT job_type, status, count(*)::float8 FROM fleet_partner_jobs
			WHERE status IN ('PENDING', 'RETRY_SCHEDULED', 'CLAIMED', 'RUNNING', 'FAILED', 'DEAD_LETTERED')
			GROUP BY 1, 2`},
		{Name: "fleet_partner_jobs_oldest_due_age_seconds", Labels: []string{"job_type"}, SQL: `
			SELECT job_type, EXTRACT(EPOCH FROM now() - min(scheduled_at))::float8 FROM fleet_partner_jobs
			WHERE status IN ('PENDING', 'RETRY_SCHEDULED') AND scheduled_at <= now() GROUP BY 1`},
		{Name: "fleet_partner_jobs_expired_leases", Labels: []string{"job_type"}, SQL: `
			SELECT job_type, count(*)::float8 FROM fleet_partner_jobs
			WHERE status IN ('CLAIMED', 'RUNNING') AND lease_expires_at < now() GROUP BY 1`},

		// Wallet reconciliation: the WALLET finance projections' reconciliation
		// state. UNKNOWN / DEAD_LETTER / GAP_DETECTED are unresolved
		// divergence from payment-wallet-service.
		{Name: "fleet_partner_wallet_reconciliation", Labels: []string{"status", "freshness", "currency"}, SQL: `
			SELECT reconciliation_status, freshness_state, COALESCE(currency, 'NONE'), count(*)::float8
			FROM fleet_partner_finance_projections WHERE projection_type = 'WALLET'
			GROUP BY 1, 2, 3`},

		// Projection freshness by projection type.
		{Name: "fleet_partner_projection_rows", Labels: []string{"projection_type", "freshness"}, SQL: `
			SELECT 'trip', freshness_state, count(*)::float8 FROM fleet_partner_trip_projections GROUP BY 2
			UNION ALL SELECT 'marketplace_request', freshness_state, count(*)::float8 FROM fleet_partner_marketplace_request_projections GROUP BY 2
			UNION ALL SELECT 'private_execution', freshness_state, count(*)::float8 FROM fleet_partner_private_execution_projections GROUP BY 2
			UNION ALL SELECT 'tracking', freshness_status, count(*)::float8 FROM fleet_partner_tracking_projections GROUP BY 2
			UNION ALL SELECT 'wallet_transaction', freshness_state, count(*)::float8 FROM fleet_partner_wallet_transaction_projections GROUP BY 2
			UNION ALL SELECT 'finance_' || lower(projection_type), freshness_state, count(*)::float8 FROM fleet_partner_finance_projections GROUP BY 1, 2
			UNION ALL SELECT 'synchronization', gap_conflict_state, count(*)::float8 FROM fleet_partner_synchronization_projections GROUP BY 2`},
		{Name: "fleet_partner_projection_oldest_stale_age_seconds", Labels: []string{"projection_type"}, SQL: `
			SELECT 'trip', EXTRACT(EPOCH FROM now() - min(updated_at))::float8 FROM fleet_partner_trip_projections WHERE freshness_state <> 'CURRENT' HAVING count(*) > 0
			UNION ALL SELECT 'marketplace_request', EXTRACT(EPOCH FROM now() - min(updated_at))::float8 FROM fleet_partner_marketplace_request_projections WHERE freshness_state <> 'CURRENT' HAVING count(*) > 0
			UNION ALL SELECT 'private_execution', EXTRACT(EPOCH FROM now() - min(updated_at))::float8 FROM fleet_partner_private_execution_projections WHERE freshness_state <> 'CURRENT' HAVING count(*) > 0
			UNION ALL SELECT 'tracking', EXTRACT(EPOCH FROM now() - min(received_at))::float8 FROM fleet_partner_tracking_projections WHERE freshness_status NOT IN ('FRESH', 'AGING') HAVING count(*) > 0
			UNION ALL SELECT 'wallet_transaction', EXTRACT(EPOCH FROM now() - min(last_synced_at))::float8 FROM fleet_partner_wallet_transaction_projections WHERE freshness_state <> 'CURRENT' HAVING count(*) > 0
			UNION ALL SELECT 'finance_' || lower(projection_type), EXTRACT(EPOCH FROM now() - min(last_synced_at))::float8 FROM fleet_partner_finance_projections WHERE freshness_state <> 'CURRENT' GROUP BY 1
			UNION ALL SELECT 'synchronization', EXTRACT(EPOCH FROM now() - min(last_event_at))::float8 FROM fleet_partner_synchronization_projections WHERE gap_conflict_state <> 'CURRENT' HAVING count(*) > 0`},

		// Imports, exports and reports by type and status.
		{Name: "fleet_partner_data_jobs", Labels: []string{"kind", "type", "status"}, SQL: `
			SELECT 'import', 'orders', status, count(*)::float8 FROM fleet_partner_bulk_imports GROUP BY 3
			UNION ALL SELECT 'export', lower(export_type), status, count(*)::float8 FROM fleet_partner_export_jobs GROUP BY 2, 3
			UNION ALL SELECT 'report', report_type, status, count(*)::float8 FROM fleet_partner_report_runs GROUP BY 2, 3`},

		// Notification intents handed to notification-service, by status.
		{Name: "fleet_partner_notification_intents", Labels: []string{"status"}, SQL: `
			SELECT status, count(*)::float8 FROM fleet_partner_notification_intents
			WHERE status IN ('PENDING', 'SUBMITTING', 'OUTCOME_UNKNOWN', 'FAILED', 'DEAD_LETTERED')
			GROUP BY 1`},

		// Compliance and maintenance backlog.
		{Name: "fleet_partner_compliance_backlog", Labels: []string{"subject_type", "state"}, SQL: `
			SELECT subject_type, state, count(*)::float8 FROM fleet_partner_compliance_statuses
			WHERE state IN ('UNKNOWN', 'PENDING', 'DUE_SOON', 'EXPIRED', 'NON_COMPLIANT', 'RESTRICTED')
			GROUP BY 1, 2`},
		{Name: "fleet_partner_maintenance_backlog", Labels: []string{"kind", "priority"}, SQL: `
			SELECT 'open_work_order', priority, count(*)::float8 FROM fleet_partner_work_orders
			WHERE status NOT IN ('COMPLETED', 'CANCELLED', 'RETURNED_TO_SERVICE') GROUP BY 2
			UNION ALL SELECT 'overdue_schedule', CASE WHEN critical THEN 'CRITICAL' ELSE 'STANDARD' END, count(*)::float8
			FROM fleet_partner_maintenance_schedules
			WHERE status = 'ACTIVE' AND next_due_date < current_date GROUP BY 2`},
	}
}

// CollectDurableGauges runs every durable family once.
func CollectDurableGauges(ctx context.Context, metrics *Metrics, db platform.Querier) error {
	return platform.CollectGauges(ctx, db, metrics, DurableGaugeQueries())
}

// ObserveDurableGauges recomputes the durable families on an interval until
// ctx is cancelled. A failing family is skipped (and counted in
// karry_metrics_collection_errors_total); the rest still publish.
func ObserveDurableGauges(ctx context.Context, metrics *Metrics, pool *pgxpool.Pool, interval time.Duration, service, environment string) {
	if interval <= 0 {
		interval = 30 * time.Second
	}
	db := platform.PoolQuerier(pool)
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	collect := func() {
		if err := CollectDurableGauges(ctx, metrics, db); err != nil && ctx.Err() == nil {
			Log(service, environment, "warn", "durable_gauge_collection_failed", map[string]any{"safeErrorClass": "collection_failed"})
		}
	}
	collect()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			collect()
		}
	}
}
