# W7 report: Fleet events, delivery and workers (Sections 60-62)

Branch `fleet-s34-w7`, based on `cac3d38b`. Only fleet-partner-service and docs were changed.
Consumer contract for W8: `docs/implementation/fleet-sections-34-72/EVENT-CONSUMER-CONTRACT.md`
(committed first, in `30cd0559`, and unchanged since).

## Consumer contract (what W8 implements)

- Request: `POST {consumer origin}/internal/fleet-events/v1/events`, mounted at the receiver's root.
- Signature: `shared/go/serviceauth.SignRequest` with caller `fleet-partner-service`. Headers
  `X-Service-Name`, `X-Service-Timestamp`, `X-Service-Nonce`, `X-Service-Signature-Version: 2`, `X-Service-Signature`.
  The canonical string is `2\nfleet-partner-service\nPOST\n/internal/fleet-events/v1/events\n<ts>\n<nonce>\n<hex sha256(body)>`.
  Informational headers: `X-Fleet-Event-Id`, `X-Fleet-Event-Type`, `X-Fleet-Delivery-Attempt`, `traceparent`.
- Body: exactly one Section 61 envelope, with these fields: `eventId`, `eventType` (no `.v1`), `schemaVersion`,
  `occurredAt`, `producer`, `aggregate{type,id,version}`, `organizationId`, `actor{type,id}`, `requestId`,
  `correlationId`, `causationId`, `traceparent`, `data`, `metadata{classification,retentionClass,backfill}`.
- Response: 200, 202 or 204 means accepted. A duplicate eventId must also get 2xx. 4xx is permanent,
  except 408, 425 and 429. 408, 425, 429, 5xx, timeouts and connection errors are retried with backoff
  of 2^n seconds, capped at 300 s, up to `FLEET_EVENT_DELIVERY_MAX_ATTEMPTS`, and then dead-lettered
  for that consumer only.
- Ordering: per consumer, events are delivered in (aggregate, version) order. There is no global order.
  Delivery is at least once.
- Fleet config: `FLEET_EVENT_DELIVERY_ENABLED`, `EVENT_TRANSPORT` (`http_outbox`|`redis_stream`),
  `FLEET_EVENT_CONSUMERS` (`name|http://origin|pattern,...;...`) and `FLEET_EVENT_CONSUMER_SECRETS`.

### Inbound routes Fleet now exposes (for producers)

- `POST /internal/fleet-partner/v1/platform-events`: Fleet's existing internal HMAC (`FLEET_PARTNER_SERVICE_SECRETS`) plus a
  caller allowlist `FLEET_PLATFORM_EVENTS_ALLOWED_CALLERS`. The default allows dispatch, hauling, taxi and
  verification-compliance.
  - Accepted types: `provider.availability.changed`, `provider.verification.changed` and `vehicle.verification.changed`,
    with or without `.v1`, in either the Section 61 or the legacy flat envelope.
  - Rules: `producer` must equal the signed caller and be allowed for the type in the event registry. `data` is the
    Section 26 minimized `ContractPayload` (`subjectReference`, `sourceVersion` ≥ 1, `availabilityState`,
    `verificationState`, ...).
  - Effect: inbox dedupe by eventId (consumer `fleet-platform-events`). The synchronization projection
    (organization, type, producer, subject) moves forward by source version. Gaps and same-version conflicts open
    reconciliation cases.
  - Responses: 202 `{accepted, duplicate}`; 403 foreign caller; 422 permanent; 503 when synchronization is disabled
    (retry); 5xx retry.
- `POST /internal/fleet-partner/v1/support/events` now only accepts `FLEET_SUPPORT_EVENTS_ALLOWED_CALLERS`
  (default `support-dispute-service`). The deployment must also list that service in `FLEET_PARTNER_SERVICE_SECRETS`.
  Scoped credentials are seeded in migration 000168.
- `POST /internal/fleet-partner/v1/finance/events` now projects `wallet.entry.posted` (WALLET_ENTRY, subject
  LEDGER_ACCOUNT) and the `wallet.provider_allocation.*`, `wallet.provider_subwallet.*` and `wallet.withdrawal.*`
  events (subject PROVIDER_SUBWALLET), instead of answering 422.

## Rows closed

| Row | Commit | Files | Test |
|---|---|---|---|
| 61 envelope (nested aggregate, `data`, actor, requestId, causationId, traceparent, metadata, backfill, names without `.v1`) | 23654c08 | `internal/events/envelope.go`, `section61.go`, `outbox.go`, `internal/platform/eventctx` | `events/section61_test.go` |
| 61 readers understand both shapes | 23654c08 | `Envelope.UnmarshalJSON` | `TestWireShapeAndDualShapeDecoding` |
| Actor, request, causation and trace threaded from request and job context (publish API unchanged) | 23654c08 | `eventctx.Resolve`, `EnrichFromContext` | `TestEnrichFromContextThreadsActorRequestAndTrace` |
| 60-1 / 62.1 signed HTTP delivery with per-consumer rows, aggregate ordering, backoff, dead-letter, pause/resume, audited range replay (backfill=true) | 23654c08, 963b9461 | `events/delivery.go`, `delivery_worker.go`, `app/event_delivery.go`, `backgroundops/http/event_operations.go`, migration 000165 | `TestW7SignedDeliveryOrderingDeadLetterReplayAndPause` |
| 61 ordering on the outbox claim | 23654c08 | `outbox.ClaimBatch` (per-aggregate `seq`) | `TestW7OutboxClaimKeepsAggregateOrder` |
| Redis stream kept as an optional second transport, now also carrying the Section 61 envelope | 0983f07f | `redis_publisher.go` | `TestStreamValuesCarriesFullEnvelope` |
| 61 catalogue + AsyncAPI + contract test | 23654c08 | `section61_catalogue.go`, `docs/asyncapi/generate61.go`, `section61-events.asyncapi.json`, `internal/section61contract` | `TestEveryEmittedEventTypeIsCatalogued`, `TestAsyncAPIMatchesCatalogue` |
| 62.13 claim filter attempts<max, separate lease recovery, audited pause per job type | 963b9461 | `jobs/jobs.go`, migration 000166 | `TestW7JobRuntimePauseAttemptsAndLeaseRecovery` |
| 62.3/62.4 read-back from Hauling and Taxi | b34daf48 | `marketplace/usecases/reconciliation_worker.go` | `TestW7ReconciliationReadsBackFromOwningService` |
| 62.5/62.6 wallet-projection and CRM/SLA workers on the in-process path | 41cf4467 | `cmd/main.go` | build/vet |
| 62.7 fuel anomaly (duplicate, quantity vs capacity, odometer regression), review only, `fuel_transaction.anomaly_detected` | 41cf4467 | `fuel/usecases/anomalies.go`, `fuel/repositories/anomalies.go`, migration 000167 | `TestW7FuelAnomalySweepFlagsReviewOnlyAndEmitsOnce` |
| 60-9 read/write timeouts with per-service overrides | bb77a4d9 | `platformclients/base.go`, `clients.go`, `app/wiring.go` | `TestReadAndWriteTimeoutsAreSeparate` |
| 60-10 command envelope (additive headers, commandId stable across retries) | bb77a4d9 | `platformclients/base.go`, ADR-007 | `TestCommandEnvelopeHeadersOnWritesOnlyAndStableAcrossRetries` |
| 62.10 invoice-overdue daily at the organization's local hour, tenant-scoped, `invoice.overdue` | 4496575e | `financeops/usecases/workers.go`, `repositories/repository.go` | financeops build; see "not closed" for test depth |
| 62.8 payroll-calculation job keyed periodId:inputHash, invalidated on input change before approval | b2eba607 | `financeops/usecases/workers.go`, `payroll.go` | `TestW7PayrollCalculationJobKeyedByInputsAndInvalidatedOnChange` |
| 62.9 payroll-allocation job per approved entry, no duplicates (item status + Wallet key `payroll-allocation:<entry>`) | b2eba607 | same | covered by the shared `postPayrollItem` path (CMP027 suite green) |
| 62.12 analytics snapshot (hourly/daily/monthly, model version, immutable) | abecf1b5 | `analytics/snapshots`, migration 000169 | `TestW7AnalyticsSnapshotJobsHourlyDailyMonthlyWithModelVersion` |
| 60-3 analytics client used by a curated-event publisher | 23654c08 | `app/event_delivery.go` (`analytics-service` consumer with `AnalyticsCuratedPatterns` when its URL and secret are set, via `ANALYTICS_SERVICE_URL`) | `EventSubscriptions` |
| 60-5 Fleet half (wallet provider events projected) | c997f262 | `finance/models/requests.go`, `finance/usecases/ingestion.go`, migration 000168 | `TestW7FinanceIngestionProjectsWalletProviderEvents` |
| W8 follow-ups: platform-event ingest, support caller allowlist, platform references | c997f262 | `synchronization/platform_events.go`, `engagement/http/handler.go`, `events/outbox.go` (`enrichPlatformReferences`) | `TestW7PlatformEventIngestAndSupportCallerAllowlist`, `TestW7EligibilityEventsCarryPlatformReferences` |
| 61 emits: shift.started/ended/cancelled, leave.decided, corrective_action.overdue, approval.expired | 23b11c9c | workforce, safety, approvals | catalogue contract test; approvals/workforce/safety integration suites green |

### Section 61 names now produced under their Section 61 name by the wire rename (Fleet stores the old name)

`transport_order.*` (was `organization.orders.order.*`), `shipment.*`, `assignment.*`, `organization_offer.*`,
`provider_membership.*`, `wallet_allocation.*` (was `organization.provider_allocation.*`), `lead.*`, `quotation.*`,
`contract.*`, `sla.*`, `customer.*`, `approval.*`, `document.*`, `asset_defect.*` (was `defect.*`),
`operational_restriction.*`, `fuel_transaction.*` (was `fuel_record.*`), `support_case.*`,
`webhook_subscription.*`, `webhook_delivery.*`, `trip_projection.updated`, `projection.gap_detected`,
`projection.reconciled` (were `tracking_projection.*`). The full mapping is in `internal/events/section61.go`.

### Payload fields added for W8's eligibility receivers

Asset events carry `data.platformVehicleReference` when the asset has a `platform_vehicle_id`. Membership events
carry `data.membershipId`, `data.providerId`, `data.providerService` and `data.serviceCategory`. Fields are never
overwritten. Public webhook events are never enriched.

## Rows not closed (with reason)

- Never-emitted catalogue events that depend on other streams' state matrices (W2):
  - organization: `organization.restricted`, `organization.submitted`
  - provider, asset and training: `provider_service_role.changed`, `provider_branch.changed` (W3),
    `provider_asset.changed`, `training.expired`
  - offers and warehouse: `organization_offer.reserved`, `dock_appointment.*` states, `yard_visit.*` states,
    `packing_unit.*`, `pick_task.completed`
  - shipments and invoices: `manifest.departed/arrived/reconciled`, shipment lifecycle beyond the existing states,
    `invoice.paid/voided`, claim states
  - Each will be catalogued automatically by the contract test when its owner emits it with `.v1`.
- Not emitted (no producer surface yet):
  - `branch.activated/deactivated` (no branch activation command)
  - `user_roles.changed` and `approval.step_completed`
  - `geofence.entered/exited/dwell_exceeded` (needs a live-position feed)
  - `verification.*`
  - `wallet_projection.reconciliation_failed`, `export.*`, `automation_execution.completed/failed` (the family
    exists, keyed on the final status), `webhook_delivery.dead_lettered`
- 60-8 realtime audience registration: notification-service exposes no audience-registration API (only
  `/realtime/token`). Recorded for W8.
- 62.10 invoice-overdue: no dedicated integration test (fixtures for issued invoices are heavy). The handler is
  tenant-scoped SQL with a guarded `UPDATE ... status IN ('ISSUED','PARTIALLY_PAID')`. W2's invoice matrix must
  accept ISSUED/PARTIALLY_PAID→OVERDUE.
- Downstream timeouts: clients built through `platformclients.New` without explicit Read/Write get the split via
  `ConfigureDownstreamTimeouts` (called in `BuildComponents`). Clients built before that call, or with explicit
  options, keep their own timeout.
- 62.9: the manual `PostPayroll` route uses idempotency key `<caller key>:<entry>`, while the job uses
  `payroll-allocation:<entry>`. The item status check and Wallet's businessReferenceId (`<period>:<entry>`) prevent
  double posting, but a race between the two paths relies on Wallet deduplicating by business reference.
- 62.11 retention-enforcer dry run by default: kept deliberately (gap register says keep).

## ADRs

- `services/fleet-partner-service/docs/adr/ADR-007-w7-section61-naming-command-envelope.md`: legacy names in
  storage and Section 61 names on the wire, the command envelope in headers, and the fuel-capacity interpretation.
  ADR number 007 may collide with another stream; renumber at merge.

## Changes outside fleet-partner-service

None. (`docs/implementation/fleet-sections-34-72/EVENT-CONSUMER-CONTRACT.md` and this report are docs.)

## Config variables added (end of `Config`, W7 block; all in `.env.example`)

| Variable | Default |
|---|---|
| `FLEET_EVENT_DELIVERY_ENABLED` | false |
| `EVENT_TRANSPORT` | empty (`http_outbox`\|`redis_stream`) |
| `FLEET_EVENT_CONSUMERS` | empty |
| `FLEET_EVENT_CONSUMER_SECRETS` | empty |
| `FLEET_EVENT_DELIVERY_MAX_ATTEMPTS` | 12 |
| `FLEET_EVENT_DELIVERY_BATCH_SIZE` | 50 |
| `FLEET_EVENT_DELIVERY_POLL_INTERVAL` | 2s |
| `DOWNSTREAM_READ_TIMEOUT` | 1500ms |
| `DOWNSTREAM_WRITE_TIMEOUT` | 4s |
| `DOWNSTREAM_{READ,WRITE}_TIMEOUT_<SERVICE>` | unset (per-service overrides) |
| `ANALYTICS_SERVICE_URL` | empty (alias of the FLEET_PARTNER analytics URL) |
| `ANALYTICS_CURATED_EVENTS_ENABLED` | true (only acts when delivery is on and analytics is configured) |
| `FUEL_ANOMALY_WORKER_ENABLED` | false |
| `FUEL_ANOMALY_INTERVAL` | 15m |
| `INVOICE_OVERDUE_LOCAL_HOUR` | 1 |
| `ANALYTICS_SNAPSHOT_WORKER_ENABLED` | false |
| `FLEET_SUPPORT_EVENTS_ALLOWED_CALLERS` | support-dispute-service |
| `FLEET_PLATFORM_EVENTS_ALLOWED_CALLERS` | dispatch, hauling, taxi, verification-compliance |

## Migrations added (all paired and reversible)

| Migration | Adds |
|---|---|
| `000136_section61_event_delivery` | outbox `seq` and `section61_event_type`; consumers, patterns and deliveries tables; append-only platform operator audit |
| `000137_job_runtime_controls` | job-type controls and claim/lease indexes |
| `000138_fuel_anomaly_flags` | fuel anomaly flags |
| `000139_wallet_projection_types_and_event_callers` | widened projection_type CHECK; scoped credentials for new callers and event types; carries SECTION30-CLEANUP-RELEASE metadata |
| `000140_analytics_snapshots` | analytics snapshots (append-only) |

## Tests

PostgreSQL 18 at `127.0.0.1:55432/fleet_test_w7`. `-race` is not available (no C compiler).

- `gofmt -l` is clean on every file W7 touched. `go vet ./...` and `go build ./...` are clean.
- `go test -p 1 -count=1 ./...` passed 98 packages. Four packages first failed. After fixes, only one structural
  failure remains:
  - `internal/platform/migrationlint` `TestLoadMigrations_RealDirectoryLoadsAndPairs` and `internal/section30contract`
    `TestInventory_NumberingAndPairingIsClean` both report "non-sequential: expected 000107, found 000165".
  - This is caused by the brief's reserved ranges (W2-W6 own 000107-000164). It resolves when their migrations merge,
    or by renumbering at merge.
  - Every other failure was fixed:
    - `TestAnalyticsDegradedMode_*` (three probe events on one aggregate now claim one per pass by design; the probes
      now use distinct aggregates);
    - the latest-migration replay tip now names 000169;
    - cleanup metadata was added to 000168.
- New tests: `events/section61_test.go` (4), `section61contract` (3), `platformclients/command_envelope_test.go` (2),
  and integration `w7_*` (11). All pass.
