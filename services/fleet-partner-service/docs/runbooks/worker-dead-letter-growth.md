# Runbook: worker dead-letter growth or expired leases

## Signals

- `FleetJobDeadLetterGrowth`: `fleet_partner_jobs_by_type{status="DEAD_LETTERED"}` grew by >10/h.
- `FleetOutboxDeadLetters`: `fleet_partner_outbox_dead_lettered_by_family` > 0.
- `FleetJobLeasesExpired`: `fleet_partner_jobs_expired_leases{job_type}` / `fleet_partner_outbox_expired_leases`.
- `FleetJobBacklogOld`: `fleet_partner_jobs_oldest_due_age_seconds{job_type}` > 15m.
- `/readyz` degraded with `job_dead_letter_backlog` or `job_stale_leases` (non-critical; `/ready`
  fails closed at `FLEET_PARTNER_READINESS_JOB_DEAD_LETTER_CRITICAL` /
  `FLEET_PARTNER_READINESS_STALE_LEASE_THRESHOLD`).

## Diagnose

1. Group by `job_type` / `event_family` - one type usually dominates.
2. Read the safe error: `GET /internal/fleet-partner/v1/worker-operations/jobs?status=DEAD_LETTERED`
   then `.../jobs/:jobId/attempts` (HMAC; `WORKER_OPERATIONS_ALLOWED_CALLERS`). Tenant operators
   use `GET /fleet-partner/v1/jobs` and `/jobs/:jobId/attempts`. Errors are redacted codes, never
   payloads.
3. Expired leases with no dead letters: a worker died mid-job (OOM, deploy). Leases expire after
   `FLEET_PARTNER_JOB_LEASE_DURATION` and the job is re-claimed; check pod restarts and
   `fleet_partner_runtime_heap_inuse_bytes` / `fleet_partner_runtime_goroutines`.

## Fix, then replay

Never replay before the cause is fixed - a replay of a permanently failing job just dead-letters
again. After the fix (config, downstream recovery, code):

- jobs: `POST /internal/fleet-partner/v1/worker-operations/jobs/:jobId/retry` (or tenant
  `POST /fleet-partner/v1/jobs/:jobId/retry`); cancel jobs that must not run with `.../cancel`;
- outbox: `POST /internal/fleet-partner/v1/operations/outbox/replay` with `{"recordId": "..."}`;
- feature-specific replays: `/exports/:exportId/replay`, `/imports/:importId/replay`,
  `/search/index-jobs/:jobId/replay`, `/crm/notification-operations/:operationId/replay`,
  `/integrations/webhook-deliveries/:id/replay`, `/recurring-orders/:templateId/replay`.

Every replay is idempotent (dedupe keys, idempotency keys) and audited.

## Verify

Dead-letter gauges stop growing; `fleet_partner_job_succeeded_total` increases for the type.
