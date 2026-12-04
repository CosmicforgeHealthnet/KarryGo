# Fleet Sections 34-72: change log

Every closed gap from `00-gap-register.md` / `02-events-workers.md`, with its commit. Work
streams W2-W8 report in `12-w2-report.md` ... `18-w8-report.md`; their rows are copied here as
their branches are merged into `staging`.

## W1 - errors, environment, rollout (coordinator)

| Gap | Change | Commit | Proof |
|---|---|---|---|
| 63 error catalogue | `internal/platform/errorcodes/section63.go`: all 58 Section 63 codes with their HTTP status, Appendix C codes only where Section 63 has none, an alias table for the service's domain codes and a status fallback, so every error response carries a catalogue code. The specific code moves to `error.reason`. `respond` applies it behind `FLEET_PARTNER_SECTION63_ERROR_CODES` (default on). | `13231679` | `TestSection63CatalogueIsComplete`, `TestAliasTargetsAreInCatalogue`, `TestCanonicalMapping`, `TestSection63OnCarriesCatalogueCodeAndReason`, `TestSection63OffKeepsDomainCodes` |
| 67 environment contract | Every Section 67 name accepted as an alias of the existing setting (spec name wins); `PROVIDER_COMMERCIAL_FIELDS_ENABLED=true` and an unknown `PRICING_ENGINE_MODE` refuse startup; fixed `SERVICE_NAME`/`PUBLIC_BASE_PATH`/`INTERNAL_BASE_PATH` asserted; `LOG_REDACTION_ENABLED` must be true in production; production requires the wallet, notification, media and verification base URLs. | `13231679` | `TestSection67DefaultsFollowSpec`, `TestProviderCommercialFieldsMustBeFalse`, `TestSection67RejectsBadValues`, `TestSpecAliasesFeedLegacyNames`, `TestProductionRequiresMandatoryClients` |
| 67.2 DB_STATEMENT_TIMEOUT / DB_MIGRATION_LOCK_ID | Statement timeout on the runtime pool (lifted with `SET LOCAL` inside each migration); migrations run under a PostgreSQL advisory lock. | `13231679` | app and migration suites |
| 67.6 assignment values | `ASSIGNMENT_RESPONSE_TTL` (default 120s, spec) drives the marketplace response window; `PROVIDER_DECLINE_NOTE_MAX_LENGTH` drives decline-note validation. | `13231679` | marketplace suites |
| 67.7 wallet kill switch | `WALLET_ALLOCATION_KILL_SWITCH` / `FLEET_COMPANY_WALLET_KILL_SWITCH` default true. | `13231679` | config suite |
| 67.9 FEATURE_* | `FEATURE_CORPORATE_MARKETPLACE`, `FEATURE_PROVIDER_SPONSORED_ACCOUNTS` (new gates, default false); `FEATURE_PROVIDER_SUBWALLETS`, `FEATURE_PRIVATE_OPERATIONS`, `FEATURE_WAREHOUSE` aliases of the existing module switches. | `13231679` | config suite |
| 68 rollout | Marketplace writes no longer hard-coded on; per-organization allowlist (`FLEET_MARKETPLACE_ORGANIZATION_ALLOWLIST`, R5); provisioning gate (R3); onboarding pilot gate and allowlist (R2). Gates never block a response to an assignment already presented, nor Decline (68.4). | `13231679` | `TestRolloutAllowlists`, marketplace/provider/organization suites |

Staging: `deploy/platform/fleet-staging-modules.txt` switches the marketplace and sponsored accounts
on explicitly and keeps Section 63 codes off until the web app keys on them.

| 60-7 admin commands | `RESTRICT_ORGANIZATION`, `LIFT_ORGANIZATION_RESTRICTION`, `REQUEST_AUDIT_EXPORT` in Fleet's admin command dictionary; second-person approval; recorded on the justifying investigation case; restriction/lift through the Section 58.1 transition in the command transaction; lift allowed after case closure, export not; migration 000141 | `62dd3bed` | `TestPostgresFleetPlatformCommandsRecordOnTheCase` |

### Migration numbering

The work streams used reserved ranges; after merging, every new migration was renumbered into one
unbroken sequence and the strict gapless check restored (`62dd3bed`). Final numbers: W2 000107-000115,
W3 000116-000126, W4 000127-000130, W5 000131-000135, W7 000136-000140, W1 (60-7) 000141. Migration
numbers quoted in the stream sections below are the stream's original numbers.

Full Fleet suite on a fresh database after the final merge: 107 packages ok, 0 failures.

## W4 - remaining Section 59 routes (merged `ab94eba9`)

| Gap | Change | Commit | Proof |
|---|---|---|---|
| POST /allocations/{id}/cancel | Requester or approver cancels DRAFT / PENDING_APPROVAL / APPROVED allocations; refused once submitted, unknown or terminal; reason required; idempotent. Fixed a race: the worker now marks APPROVED allocations SUBMISSION_PENDING before calling payment-wallet. Migration 000140. | `4efc7a47` | `TestW4*` allocation tests |
| POST /inspections/{id}/items | Incremental item results, one row per (inspection, item code), frozen by trigger after completion; completion merges recorded items with its body; version bump refuses stale completion. Migration 000141. | `25cf71f0` | `TestW4*` inspection tests |
| POST/GET /inventory-items | Item master (unit, lot, serial, expiry rules, status) referenced by stock lines; both receiving paths enforce the master's rules. Migration 000142. | `80873be4` | `TestW4*` inventory tests |
| POST /contracts/{id}/amendments | Amendment of an ACTIVE contract with effective dates and reason, through the activation approval policy, immutable by trigger; activation via `.../amendments/{amendmentId}/activate` creates the next version. Migration 000143. | `af30e7f2` | `TestW4*` contract tests |
| GET /provider-performance | Organization-wide summaries (from/to, branchId, providerId, cursor, branch-scoped), marketplace + private work, declines/expiries/cancellations separate, safety declines counted for review only. | `72b53412` | `TestW4*` performance tests |

Notes: permission codes follow the service's existing names; event names keep `.v1` until W7's rename.
Defect found and sent to W2: a contract in AWAITING_APPROVAL never reaches APPROVED.

## W6 - observability, runbooks, ADRs, CI (merged `d16c5ae2`)

| Gap | Change | Commit |
|---|---|---|
| 65.1 endpoints | `GET /healthz`; `GET /readyz` (200 `degraded` for non-critical failures: event transport, backlogs, open downstream circuits; 503 for critical); `GET /version` (build info + highest applied migration); `GET /internal/fleet-partner/v1/status/dependencies` behind service auth, no URLs or secrets. `/health`, `/live`, `/ready` unchanged. | `80c07164` |
| 65.2 SLOs | `docs/section65-slos.md`: targets, measurement from emitted metrics, error-budget policy; real histogram buckets make P95 measurable | `5bb6d815`, `16e98b7b` |
| 65.3 metrics | Every missing family with low-cardinality labels; DB-derived gauges (backlogs, lags, freshness, wallet reconciliation) recomputed on `FLEET_PARTNER_DURABLE_METRICS_INTERVAL` | `80c07164` |
| 65.3 alerts | `deploy/monitoring/fleet/` alert rules + dashboard; test checks every referenced metric is emitted, histograms have buckets, labels low-cardinality, runbook links exist | `b46b9904` |
| 65.4 logging/tracing | Logs carry actor type and resource type/id; pgx query tracer (duration + DB spans); server spans; stdlib OTLP/HTTP JSON exporter (`OTEL_EXPORTER_OTLP_*`) | `80c07164` |
| 65.5 runbooks | 13 runbooks (5 missing, 7 dedicated, open dependency circuits), all named routes/flags/metrics verified | `5bb6d815` |
| 72 deviations | ADR-007 IDs/archived_at, ADR-008 environment names, ADR-009 HS256 tokens vs JWKS, ADR-010 route-class paths, ADR-011 observability choices, ADR-012 no seeds/.air.toml | `c6b7351d` |
| 71.8.2 CI | gofmt over the whole Fleet module, `promtool check rules`, gitleaks secret scan, Linux `fleet-race` job required by acceptance | `c846bd19` |

Tests: full Fleet suite 99 packages ok; `internal/integration` needs more than the default 10-minute timeout (CI uses 1200s) and passed in 819s with a 45-minute timeout. `-race` runs only in CI (no C compiler here).

## W7 - events, delivery, workers, command envelope (merged `af29bf53`)

| Gap | Change |
|---|---|
| 61 envelope | Outbox stores actor, requestId, causationId, traceparent, metadata (classification, retentionClass, backfill) from request/job context; everything sent out uses the Section 61 envelope (nested aggregate, `data`, names without `.v1`, e.g. `transport_order.*`, `asset_defect.*`, `wallet_allocation.*`); Fleet readers accept both shapes; AsyncAPI catalogue generated from code with a contract test. ADR-013. |
| 62-1 / 60-1 delivery | Signed HTTP delivery (`POST /internal/fleet-events/v1/events` on each consumer, contract in `EVENT-CONSUMER-CONTRACT.md`), one delivery row per consumer in the event's transaction, per-aggregate ordering, backoff, per-consumer dead letter; audited operator routes to pause/resume a consumer, list dead letters, replay one delivery or an event range (`backfill=true`). Redis stream stays optional and carries the same envelope. Migration 000165. |
| 62 workers | Reconciliation reads back from Hauling and Taxi too; wallet-projection and CRM/SLA workers start in-process; fuel-anomaly worker (flags only, `fuel_transaction.anomaly_detected`; 000167); payroll calculation job keyed `periodId:inputHash`, re-queued on input change; payroll allocation one job per approved entry; invoice-overdue daily at each organization's local hour (`invoice.overdue`); analytics snapshots hourly/daily/monthly with model version (000169); job claim requires attempts < max, separate lease recovery, audited pause/resume per job type (000166). |
| 60-9 / 60-10 | Command envelope headers on internal writes (stable commandId across retries; bodies unchanged); `DOWNSTREAM_READ_TIMEOUT` / `DOWNSTREAM_WRITE_TIMEOUT` with per-service overrides. |
| 60-3 analytics | Curated event set delivered to analytics-service when configured. |
| 61 new events | shift.started/ended/cancelled, leave.decided, corrective_action.overdue, approval.expired. |
| W8 follow-ups | `/finance/events` maps wallet.entry.posted and provider_allocation/subwallet/withdrawal (000168); asset events carry `platformVehicleReference`, membership events carry membershipId/providerId/providerService/serviceCategory; new `POST /internal/fleet-partner/v1/platform-events` for provider availability/verification and vehicle verification; `/support/events` restricted to `FLEET_SUPPORT_EVENTS_ALLOWED_CALLERS` (default support-dispute-service). |

Still open after W7: events that depend on W2/W3 transitions (organization.restricted/submitted, manifest and shipment lifecycle, invoice paid/voided, claim states, provider branch/service-role/asset changes, offer reserved, dock/yard/packing/pick); events with no producer yet (geofence entered/exited/dwell, branch activate/deactivate, user_roles.changed, approval.step_completed, verification.*, wallet_projection.reconciliation_failed, export.*, webhook_delivery.dead_lettered); 60-8 realtime audience (notification-service has no API).

## W5 - security, privacy, audit (merged `81a52087`)

| Gap | Change | Commit |
|---|---|---|
| 56 privacy requests / 71.6.5 | Approved EXPORT/ERASURE requests run in a crash-safe worker (`PRIVACY_ERASURE_WORKER_ENABLED`, default false): export = 24h PRIVACY_SUBJECT file; erasure re-checks legal holds, refuses live relationships, anonymizes organization-held fields in batches, never touches safety/financial/payroll/audit records, writes its own completion report; events on completion/failure; approval needs step-up | `622e11be` |
| 56 /security-events | New security-event store (authz denials on sensitive/high-risk routes, step-up failures, rate-limit denials, cross-tenant attempts, session revocations, refresh reuse) merged with auth events, cursor paging and filters | `46a0536b` |
| 56 session risk | Four explainable rules -> risk record + `security.risk_detected`; HIGH risk may require step-up (`SESSION_RISK_STEP_UP_ENABLED`); never suspends | `46a0536b` |
| 64.6 audit | outcome, ip_hash, ua_hash (existing rows SUCCESS); hash chain v2 with v1 still verifying; denied high-risk attempts audited at the authorization layer; before/after permission hashes; assignment responses record session and device | `46a0536b` |
| 64.4 / 57.7 | Envelope encryption with key ids behind a KMS interface (`FIELD_ENCRYPTION_KEY_ID`, `FIELD_ENCRYPTION_KEYS`); idempotency response bodies, webhook secrets and restricted notes sealed; `cmd/fieldcrypto-backfill` (idempotent); idempotency records gain resource_type/resource_id. ADR-014 (no cloud KMS). | `98a72f74` |
| 64.1 / 71.6.1 | Optional iss/aud/nbf, strict HS256 header; Fleet tests reject wrong audience/issuer, alg none, wrong algorithm, expired, not-yet-valid, revoked session | `29b79467` |
| 56.4 / 64.5 retention | `retention_action.completed/failed`; retention holds for open claims, unsettled invoices and invoices issued in the current month | `622e11be` |
| 56 provider departure | Minimises invitation contacts, leave reasons and medical notes of ended memberships once retention allows and no legal hold (`PROVIDER_DEPARTURE_MINIMISATION_ENABLED`) | `622e11be` |
| 64.3 visibility | `internalPayoutVisible` organization setting (fare and commission always hidden); encrypted MEDICAL/SAFETY restricted notes with their own permission and audited reads; AUDIT_EVENTS export (audit.read + step-up, 24h) | `622e11be` |

Partial, recorded: plaintext contact and coordinate columns that features search on are not yet encrypted (need blind indexes, ADR-014); "open tax period" approximated as the current calendar month; `AuditCapturePolicy=NONE` does not yet suppress ip/ua hashes. Migrations 000150-000154.

## W3 - schema catalogue (merged `37e256a9`)

| Gap | Change |
|---|---|
| 57.2 provider branches | `provider_branch_assignments` with one active primary kept equal to `home_branch_id`; `POST /providers/{id}/branches` (idempotent), `provider_branch.changed` |
| 57.2 decline events | Append-only `provider_decline_events` written by all three decline paths; `GET /providers/{id}/declines` reads it |
| 57.2 availability projection | Not built: no producer of the availability event exists, so it would never be written; availability stays computed on read (ADR-015) |
| 57.5 | `route_assignments` written on route publish and moved by stop decisions/expiry/cancel; `work_order_tasks` with add/complete routes (completion needs every task done); `inventory_locations` / `inventory_balances` maintained by every stock movement in the same transaction, non-negative |
| 57.6 | `inventory_lots` from receiving; append-only `receivable_ledger_entries` (issue, payment, credit note, write-off) with `POST /receivables/{id}/write-off` and `GET /receivables/{id}/ledger`; `payroll_entries` from calculation linked to the paying allocation; stored monthly `provider_statements` (missing months generated on read); `budget_lines` with real cost-centre references (existing budgets migrated); cost allocations accept fuel, work-order and payroll sources checked against the source total |
| 57.7 | Wallet and sub-wallet balance rows kept by the projection refresh; `dead_letter_messages` filled by triggers on jobs, outbox, inbox and webhook deliveries, auto-resolved on replay, with audited operator list/resolve routes |
| 57.8 runtime role | `scripts/db/runtime-role.sql` creates `fleet_partner_runtime` (data only, no DDL, no UPDATE/DELETE/TRUNCATE on append-only tables); a test proves it; deploy steps in `docs/configuration.md` |

Partial: feature-specific dead-letter states (CRM notifications, finance operations, exports) are not mirrored into the generic register; `quantity_reserved` stays 0 (parts have no reservation flow). Migrations 000120-000130.

## W2 - state machines and lifecycle routes (merged `9553a398`)

| Gap | Change |
|---|---|
| 58.1 organization | REJECTED, RESTRICTED, CLOSURE_PENDING with the full transition matrix; closure checkers read Fleet's own data (open work, pending wallet commands, open payroll, legal holds, open exports) so closure is possible when clear (000107) |
| 58.2 membership | TEMPORARILY_UNAVAILABLE (`/unavailable`, `/available`), service-role and compliance activation gates, `POST /providers/{id}/activate` (idempotent), worker for invitation expiry and ENDING->REMOVED (000112) |
| 58.3 offer | Guarded status writes; delegated acceptance RESERVED until the source confirms, released on refusal; source expiry -> EXPIRED; `cancelOpenWork` writes audit and outbox; unconfirmed reservations expire |
| 58.5 order | EXECUTION_REQUESTED and `POST /orders/{id}/request-execution` (never a second request); SUBMITTED / READY_FOR_DISPATCH / IN_EXECUTION derived as `specStatus` (000113) |
| 58.6 shipment | Full delivery matrix; DELIVERED requires the required proof, otherwise EXCEPTION; manifest close sets MANIFESTED (000114) |
| 58.7 asset | Matrix enforced by trigger; retired asset can no longer be BLOCKED; retirement needs approval; `POST /assets/{id}/reserve` with reservation and INSPECTION_DUE sweep (000108) |
| 58.8 work order | New states; approve only from PENDING_APPROVAL; requester cannot approve; cost-threshold approval (`FLEET_PARTNER_WORK_ORDER_APPROVAL_THRESHOLD_MINOR`, default NGN 500,000 — product owner to confirm) (000110) |
| 58.9 invoice | Approve only from PENDING_APPROVAL; no self-approval; REJECTED (`POST /invoices/{id}/reject`); void needs approval and issues a reversal credit note; OVERDUE set on invoices; status history (000109) |
| 58.10 receipt | Status history; legacy direct-stock receipt goes through the aggregate (000115) |
| App B inspection | FAIL_NONCRITICAL / FAIL_CRITICAL, old values still read (000111) |
| CRM contract (W4 finding) | Approval decision moves AWAITING_APPROVAL -> APPROVED (or DRAFT on rejection/expiry/invalidation) with history, audit and outbox |

Partial (ADR-016): no asset draft/pending_verification (nothing creates unverified assets); receipts cannot start in DRAFT until a submit route exists; providers cannot set themselves unavailable (company routes only); three order statuses derived, not stored.

Fixed at the merge: W7's daily overdue job bypassed the invoice transition (now uses it, with history; test added); events added by W2-W5 catalogued for Section 61.

## Closing round X1-X5 (merged 2026-12-04)

Five more streams closed what the W rounds left partial, plus Section 66, which the gap
register had not tracked. Reports: `21-x1-report.md` ... `25-x5-report.md`. Migrations
000142-000150 (X2 142-144, X4 145-146, X1 147-149, X5 150).

| Stream | Gap | Change |
|---|---|---|
| X1 | 58.7 asset | DRAFT and PENDING_VERIFICATION; `draft:true` on create, submit-verification / verify / reject-verification (separation of duties); unverified assets cannot be reserved or matched (000147, ADR-017) |
| X1 | 58.10 receipt | DRAFT receipts and `POST /warehouse-receipts/{id}/submit` with history, audit and outbox |
| X1 | 58.2 membership | Provider self-service `/unavailable` and `/available` through the same transition as the company routes; a provider cannot clear a company-set unavailability |
| X1 | 58.5 order | `spec_status` stored as a generated column, backfilled, filterable (000148) |
| X1 | 57.5 parts | Work-order part reservations: reserve / issue / release, released on complete or cancel, `quantity_reserved` maintained under locks, 409 `inventory_insufficient` (000149) |
| X2 | 64.6 | `AuditCapturePolicy=NONE` drops ip/ua hashes and network metadata before hashing |
| X2 | 57.7 | 13 feature failure sources mirrored into the dead-letter register, list shows source (000142) |
| X2 | 64.5 | Real tax-period record; close route (high risk, step-up, audited, `tax_period.closed`); postings into a closed period refused; retention holds read it (000143) |
| X2 | 64.4 | Personal contact and capture-location columns sealed with envelope encryption; keyed blind indexes keep login lookups; in-service backfill (`cmd/fieldcrypto-backfill`); place coordinates and business contacts deliberately left plain (000144, ADR-014 update) |
| X3 | 61 | 271 of 289 catalogue names produced under spec names: 30 new emitters, 33 ADR-013 renames, 43 payload-qualified names (ADR-019); geofence names on the existing evaluator; 15 names with no Fleet state change recorded in ADR-019. Fixed `expense.submitd`, `sla.created` on edit, untracked backtick names |
| X4 | 60-2 | Availability / verification producers in hauling, dispatch, taxi and verification-compliance; Fleet ignores unknown subjects (202, inbox) and keeps a forward-only availability projection (000145, ADR-015 update) |
| X4 | Hauling marketplace | Open-marketplace matcher and accept refuse providers whose Fleet organization or membership is restricted |
| X4 | 60-8 | notification-service realtime audience API; Fleet registers each organization's active staff and publishes event references; `POST /realtime/token` (000146) |
| X5 | 66 / 71.8.1 | `docs/section66-test-traceability.json` maps all 103 IDs (98 covered, 5 infrastructure-bound with ADR-021) with a contract test; about 90 new `TestSection66_*` tests |
| X5 | Defects found by those tests | Route hard constraints evaluated separately (ROUTE-003) and stale plans refused; nested atomic order create; proof purpose check and one-time supersession (000150); compliance requirements by service/jurisdiction/asset and revocation consumer; dock overlap under lock; payroll allocation marks POSTED; ineligible-at-accept assignments reassigned; source cancellation cancels assignments; dispatcher/provider deadlock fixed; split identity returns 409 before any write; a membership with a sub-wallet balance stays ENDING; future schema versions quarantined; backfill events not sent live; job errors redacted (one redaction helper); separate safety-response rate-limit bucket; export worker re-checks the requester; import commit re-checks the file hash; expired provider invitations refused; static organization-scope test over every tenant table |

Fixed at the merge: X3's tracking prior-state read opened no sealed location (X2) and
lacked an organization filter; part-balance updates and the manifest package snapshot
gained organization filters (TEN-003); X1's five tests traced in the Section 66 file.
Two X5 tests were corrected after X4 (they sent platform events about subjects Fleet does
not manage, which X4 now ignores), and the step-up wallet HTTP test was given a real
repository (it passed only because a nil-pointer panic was recovered as an error).

## Closing round X6-X7 and the coordinator fixes (merged 2026-12-04)

Reports: `26-x6-report.md`, `27-x7-report.md`. No Fleet migrations, events or config.

| Stream | Gap | Change |
|---|---|---|
| Coordinator | 71.7.3 / 58.8 | Return to service refused (403 `approval_self_decision_forbidden`) when the person who completed the work order tries to release the asset; the completer is read from the append-only work-order history |
| X6 | 60-2 | Last producer gaps: taxi scheduled-risk recovery, dispatch bulk bike suspension, hauling profile submission (see outside-Fleet rows) |
| X6 | 57.7 / 60-3 | Marketplace command read-back runs as the durable job `MARKETPLACE_COMMAND_RECONCILE` (lease, retry, dead-letter, pause, metrics), one job per interval bucket, in the API process and `cmd/worker`; `ClaimDue` leases what it claims and skips in-flight commands younger than the lease |
| X6 | Projection location | No change: no producer has coordinates at a state change and the event payload has no location field; the column stays NULL (reason in the X6 report) |
| X7 | 71.3.1 | `internal/routecatalogue` holds the one live-route enumeration; `docs/openapi/generate_core.go` writes `fleet-core-tenant` (158 operations), `fleet-core-internal` (27) and `fleet-route-catalogue` (all 932 served routes) with permission, auth class, risk class, header flags and Section 63 error examples; `openapi_coverage_test.go` fails on any undocumented, stale or incomplete route |
| Coordinator | Found by X7 | `DELETE /organizations/:organizationId/documents/:documentId` was live without an objectauth declaration; it now declares `organization.update` |

Not changed: the CRM customer-token routes are keyed in riskregistry and objectauth under
`/fleet-partner/v1/quotations/...` but served under `/fleet-partner/public/v1`. The public
group runs no registry rate limiter (the handler limits token attempts itself), so the
keys have no runtime effect. Re-keying touches four registries; it is left as a naming
clean-up.

## Changes outside fleet-partner-service

Every change to another service, `shared/go` or deployment files, by stream.

| Stream | Service / path | Change | Why | Compatibility |
|---|---|---|---|---|
| W1 | `deploy/platform/fleet-staging-modules.txt` | Three explicit staging flags | New code defaults would otherwise change staging behaviour | Staging behaviour unchanged |
| W3 | payment-wallet-service wallet handler | Wallet and earning-account reads also return the balances the service already stores | 57.7 balance rows | Additive response fields; service vet and tests pass |
| W1 | `shared/go/admincommand/specs.go` | Fleet dictionary gains three approval-required, case-bound commands (60-7) | Admin console had no command to restrict a company or request an audit export | Additive; admin-backoffice reads the dictionary generically (no code change, tests pass); all 11 users build |
| W5 | `shared/go/auth/token.go` | Optional iss/aud/nbf claims (`WithIssuerAudience`), nbf checked when present, non-HS256 headers refused | 64.1 | Default signers unchanged; every producer already signs HS256; shared tests pass and every importer builds |
| W6 | `shared/go/observability` | Opt-in histogram buckets | P95 measurement (65.2) | Services that register no buckets produce identical output; all users build |
| W6 | `.github/workflows/section31-mandatory.yml` | Whole-module gofmt, promtool, gitleaks, required Linux race job | 71.8.2 | No gate weakened |
| W6 | `deploy/monitoring/fleet/` (new) | Prometheus rules + dashboard | 65.3 | New files |
| W8 | `shared/go/fleetevents` (new) | Receiver for `POST /internal/fleet-events/v1/events`: Section 61 envelope parsing, HMAC caller check (`fleet-partner-service`), inbox dedupe by eventId, payload redaction for sensitive classes, restriction helpers | One implementation of the Fleet event contract for every consumer | New package; nothing existing changed |
| W8 | driver-dispatch-delivery-service (`000081`) | Consumes Fleet organization/membership/asset events into its existing authority-restriction table; eligibility also checks membership restrictions | 60-1: suspended organizations, inactive memberships and blocked vehicles stop being matched | `DISPATCH_FLEET_EVENTS_CONSUMER_ENABLED` default false; additive migration |
| W8 | driver-taxi-service (`032`) | Same consumer into authority restrictions | 60-1 | `TAXI_FLEET_EVENTS_CONSUMER_ENABLED` default false |
| W8 | driver-hauling-service (`037`) | Same consumer; private execution checks membership restriction; identity resolve adds `matchClassification` (no_match/single_match/split_match/ambiguous_match) | 60-1, 60-6 | `HAULING_FLEET_EVENTS_CONSUMER_ENABLED` default false; old MATCHED/NOT_FOUND/CONFLICT outcome unchanged |
| W8 | support-dispute-service (`012`) | Organization-scoped minimized read of `GET /admin/complaints/:id` for `fleet-partner-service` (by `X-Organization-ID`, others 404); trigger + relay of `support.case.changed` to Fleet `/support/events` | 60-4 (Fleet got 403), 60-2 | `SUPPORT_DISPUTE_FLEET_COMPLAINT_READ_ENABLED`, `SUPPORT_DISPUTE_FLEET_CASE_EVENTS_ENABLED` default false; admin read unchanged |
| W8 | payment-wallet-service | Organization-scoped ledger-entry read (org wallet and provider sub-wallet lines, paged, platform accounts refused); `wallet.entry.posted.v1` producer on the finance outbox | 60-5 | `PAYMENT_WALLET_WALLET_ENTRY_EVENTS_ENABLED` default false (keep off until Fleet maps the event, see open items) |
| W8 | analytics-service (`012`) | Stores one curated row per Fleet event (payload removed for confidential/restricted/personal) | 60-1 / 24 | `ANALYTICS_FLEET_EVENTS_ENABLED` default false |
| W8 | notification-service (`013`) | Audit inbox for Fleet events; sends nothing | 60-1 | `NOTIFICATION_FLEET_EVENTS_ENABLED` default false |
| X4 | `shared/go/fleetevents/platform_producer.go` (new) | One platform-event producer: outbox append, contiguous versions, state de-dupe, linked-organization emit, signed relay | 60-2 | New file |
| X4 | driver-hauling-service (`038`) | Availability and approval/truck verification events to Fleet; open-marketplace matcher and accept refuse org/membership-restricted providers | 60-2, marketplace restriction | `HAULING_FLEET_PLATFORM_EVENTS_ENABLED` default false; restriction check only applies to providers with an active org link and an applied Fleet restriction |
| X4 | driver-dispatch-delivery-service (`000082`) | Availability, provider verification/suspension and bike decision events | 60-2 | `DISPATCH_FLEET_PLATFORM_EVENTS_ENABLED` default false; same statements without the producer |
| X4 | driver-taxi-service (`033`) | Availability events from operational-state transitions and forced-offline | 60-2 | `TAXI_FLEET_PLATFORM_EVENTS_ENABLED` default false |
| X4 | verification-compliance-service (`000007`) | Provider standing/expiry and vehicle document decisions/expiry events (owning service named, organization resolved by Fleet) | 60-2 | `VERIFICATION_COMPLIANCE_FLEET_PLATFORM_EVENTS_ENABLED` default false |
| X4 | notification-service (`014`) | Internal realtime audience API (register/update/read/remove/publish) over the websocket hub | 60-8 | `NOTIFICATION_REALTIME_AUDIENCES_ENABLED` default false; routes absent while off |
| X6 | driver-taxi-service | `ReopenForRecovery` takes the provider OFFLINE through the operational-state `Transition` inside the reopen transaction (history row, `provider.availability.changed`); booking repository gets `WithOperationalStates`, wired in `cmd/main.go` | 60-2 | No migration; event only when `TAXI_FLEET_PLATFORM_EVENTS_ENABLED`; the missing history row is now written |
| X6 | driver-dispatch-delivery-service | `SuspendAllBikesForProvider` is one transaction emitting one `vehicle.verification.changed` SUSPENDED per bike actually changed | 60-2 | No migration; an audit-insert failure now rolls the suspension back (it was ignored before) |
| X6 | driver-hauling-service | Profile submission moving `profile_required` to `pending_verification` emits `provider.verification.changed` PENDING for active organization links (`WithPlatformEvents`, wired in `cmd/main.go`) | 60-2 | No migration; behind `HAULING_FLEET_PLATFORM_EVENTS_ENABLED` |

## Handoffs (not backend; recorded for the owners)

- Fleet web app: switch error handling to Section 63 codes (`authentication_required`,
  `validation_error`, `rate_limit_exceeded`, `downstream_unavailable`, `mfa_required`,
  `invalid_token`, ...); read `error.reason` for the specific case. Then set
  `FLEET_PARTNER_SECTION63_ERROR_CODES=true` on staging.

## Open cross-service items (from W8)

- CLOSED by W7: finance event mapping, platform vehicle reference on asset events, platform-events ingest route, support-dispute-service trusted on `/support/events` (deployment must still add its secret to `FLEET_PARTNER_SERVICE_SECRETS`).
- CLOSED by X4: producers of provider.availability.changed / provider.verification.changed / vehicle.verification.changed.
- CLOSED: 60-7 admin emergency restriction / audit export (`62dd3bed`).
- CLOSED by X4: Hauling open-marketplace matching now refuses providers whose organization or membership is restricted.
