# Runbook: event consumer lag, outbox backlog or source-version gap

## Signals

| Alert | Metric | Meaning |
| --- | --- | --- |
| `FleetOutboxOldestPendingWarning` / `Critical` | `fleet_partner_outbox_oldest_pending_age_by_family_seconds` (>30s / >2m) | Fleet is not publishing its own events |
| `FleetInboxLag` | `fleet_partner_inbox_oldest_unprocessed_age_seconds{consumer}` | a consumer is not finishing deliveries |
| `FleetInboxGap` | `fleet_partner_inbox_open_gaps{source,aggregate_type}`, `fleet_partner_sync_projection_gaps{state="GAP"}` | a source version was skipped |
| `FleetProjectionStale` | `fleet_partner_projection_oldest_stale_age_seconds{projection_type}` | projections are not current |

`fleet_partner_inbox_deliveries_total{result}` shows duplicates (`duplicate`, harmless),
crash recovery (`redelivered`) and contract violations (`payload_mismatch`, see
`cross-tenant-suspicion.md`).

## Outbox backlog

1. `/readyz`: `outbox_publisher` unavailable means Redis (the configured event transport) is
   unreachable while Redis was configured; `outbox_backlog` means the backlog crossed
   `FLEET_PARTNER_READINESS_OUTBOX_BACKLOG_CRITICAL` or `FLEET_PARTNER_READINESS_OUTBOX_STALE_AFTER`.
   Both are non-critical: the API keeps serving and every event stays durably `PENDING`.
2. Confirm a worker is running (`FLEET_PARTNER_WORKER_ENABLED=true` on exactly the intended
   deployment) and that `FLEET_INTEGRATIONS_KILL_SWITCH` is not set (it stops the outbox worker).
3. Snapshot: `GET /internal/fleet-partner/v1/operations/backlogs` (HMAC, caller in
   `WORKER_OPERATIONS_ALLOWED_CALLERS`).
4. Expired leases (`fleet_partner_outbox_expired_leases`) are reclaimed automatically on the
   next claim; a persistent count means the publisher is crashing mid-batch - check logs.
5. Dead letters: see `worker-dead-letter-growth.md`.

## Inbox lag or gap

1. Identify the consumer from the `consumer` label (`<producer>:<consumer>` for stream
   consumers, `fleet-finance`, document ingestion).
2. Gaps are never "fixed" by editing projection rows. The owning source re-sends the missing
   versions; operators trigger reconciliation instead:
   - synchronization: `GET /fleet-partner/v1/synchronization/reconciliation-cases`,
     `POST /fleet-partner/v1/synchronization/reconciliation-cases/:caseId/reconcile`,
     `POST /fleet-partner/v1/synchronization/dead-letters/:deadLetterId/replay`;
   - finance: `POST /fleet-partner/v1/finance/reconciliation-cases/:projectionId/read-back`.
3. If the source service is down, its circuit opens (`fleet_partner_circuit_breaker_state`,
   `GET /internal/fleet-partner/v1/status/dependencies`); wait for recovery, then reconcile.

## Verify

Ages fall under 30s, `fleet_partner_inbox_open_gaps` returns to 0, `/readyz` back to `ready`.
