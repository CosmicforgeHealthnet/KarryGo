# Runbook: database unavailable or slow

Owner: Fleet on-call. Severity: critical when writes fail, warning when slow.

## Signals

- `GET /readyz` returns 503 with `{"dependency":"postgres","status":"unavailable","critical":true}`
  (or `migrations` / `audit_persistence`). `GET /ready` returns 503 too.
- Alerts `FleetDBQueryErrors` (`fleet_partner_db_query_errors_total`),
  `FleetDBQueryLatencyHigh` (`fleet_partner_db_query_duration_seconds_bucket` by `operation`),
  `FleetHTTPLatencyP95High`, `FleetHTTP5xxFastBurn`.
- Pool saturation: `fleet_partner_db_pool_acquired_conns` near `fleet_partner_db_pool_max_conns`,
  rising `fleet_partner_db_pool_empty_acquire_count_total` / `..._canceled_acquire_count_total`.
- `db_slow_query` log lines (operation, durationMs, traceId; never SQL text).

## First five minutes

1. Confirm scope: `GET /healthz` must still answer 200 (liveness never touches the
   database, so the orchestrator will not restart-loop the pods). If `/healthz` fails
   the process itself is unhealthy - see `bad-deployment-or-migration.md`.
2. Check the managed PostgreSQL console for the Fleet database (instance health, failover
   in progress, storage full, connection limit).
3. Look at `fleet_partner_db_query_duration_seconds_bucket` by `operation`: if only one
   operation regressed, suspect a plan change or lock; if all did, suspect the instance.

## Mitigate

- Lock contention: find blockers with `SELECT pid, wait_event_type, state, query_start,
  left(query, 80) FROM pg_stat_activity WHERE datname = current_database() ORDER BY query_start;`
  and terminate only the blocking session after confirming it is not a migration.
- Connection exhaustion: lower load by scaling the dedicated worker deployment to zero
  (`FLEET_PARTNER_WORKER_ENABLED=false` on API pods also stops in-process workers); jobs and
  outbox rows are durable and resume when workers return - nothing is lost.
- Do not raise `FLEET_PARTNER_DATABASE_MAX_OPEN_CONNECTIONS` above the instance limit divided
  by the replica count.

## Recover and verify

- `/readyz` returns 200 `ready`; `fleet_partner_db_query_errors_total` stops increasing.
- Durable backlogs drain: `fleet_partner_outbox_pending_by_family`, `fleet_partner_jobs_by_type`.
- If data loss is suspected, follow `regional-disaster.md` (restore path) - never hand-edit rows.
