# Fleet Sections 60-62: contracts, events and workers - open gaps

Re-audited 2026-12-03 at `f252cd4a` against `spec-v2-audit/B-events-integrations.md`.
Owners: W7 (Fleet events/workers), W8 (changes in other services).

## Section 60 - cross-service

| # | Gap | Owner |
|---|---|---|
| 60-1 | No service consumes Fleet events; no signed ingest endpoint anywhere (ADR-005) | W7 + W8 |
| 60-2 | No producer of provider.availability.changed, provider.verification.changed, vehicle.verification.changed, wallet.entry.posted; support.case.changed never delivered to Fleet | W8 |
| 60-3 | AnalyticsServiceClient declared, never called | W7 |
| 60-4 | Fleet calls support `/admin/complaints/:id`, restricted to admin-backoffice (403) | W8 |
| 60-5 | Wallet has no WALLET_ENTRY read; provider_allocation/subwallet/withdrawal events map to no projection | W7 + W8 |
| 60-6 | Hauling resolve returns MATCHED/NOT_FOUND, not no_match/single_match/split_match/ambiguous_match | W8 |
| 60-7 | Admin backoffice has no organization approval / emergency restriction / audit export commands toward Fleet | W8 |
| 60-8 | No realtime audience registration with notification-service | W7 |
| 60-9 | One client timeout; no read/write split | W7 |
| 60-10 | No 60.1 command envelope (commandId, expiresAt, actor) on internal calls | W7 |

## Section 61 - envelope and catalogue

- Envelope: aggregate flat not nested; `payload` not `data`; missing actor, requestId,
  causationId, traceparent, metadata (classification, retentionClass, backfill); schemaVersion
  hard-coded; names still carry `.v1` (ADR-005 rename not done).
- Ordering: outbox claim ordered by available_at, not aggregate/version.
- 61.9: no backfill flag; replay single record only; no event-range replay or pause by job type.
- Never emitted (or emitted under another name):
  - 61.1 organization.restricted, organization.submitted, branch.activated/deactivated,
    user_roles.changed, approval.step_completed, approval.expired
  - 61.2 provider_service_role.changed, provider_branch.changed, provider_asset.changed,
    shift.started/ended/cancelled, leave.decided, training.expired
  - 61.3 organization_offer.reserved, trip_projection.*, projection.gap_detected/reconciled
  - 61.4 manifest.departed/arrived/reconciled, shipment lifecycle (partial), transport_order.*
    and lead.* under other names
  - 61.5 asset_defect.* (named defect.*), fuel_transaction.anomaly_detected,
    geofence.entered/exited/dwell_exceeded
  - 61.6 verification.*, corrective_action.overdue, claim states
  - 61.7 dock_appointment.*, yard_visit.*, packing_unit.*, pick_task.completed
  - 61.8 invoice.paid/overdue/voided, wallet_projection.reconciliation_failed,
    wallet_allocation.* (named organization.provider_allocation.*), export.*,
    automation_execution.completed/failed, webhook_delivery.dead_lettered

## Section 62 - workers

1. outbox-publisher: Redis stream or disabled only; no signed HTTP delivery; claim order.
2. inbox consumers: no external producer posts to /tracking/events or /support/events.
3. assignment-execution-reconcile / 4. trip-projection-reconcile: read back from Dispatch only.
5. wallet-projection-reconcile and 6. sla-monitor: started only in cmd/worker, not cmd/main in-process path.
7. fuel-anomaly: one rule, no event, behind SECTION24 flag.
8. payroll-calculation / 9. payroll-allocation: no durable jobs.
10. invoice-overdue: interval, not daily at organization local time.
11. retention-enforcer: dry run by default (deliberate safety default; keep, document).
12. analytics-snapshot: no job type.
13. job runtime: claim lacks attempts<max filter; lease recovery folded into claim; no pause per job type.
