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

## Changes outside fleet-partner-service

Every change to another service, `shared/go` or deployment files, by stream.

| Stream | Service / path | Change | Why | Compatibility |
|---|---|---|---|---|
| W1 | `deploy/platform/fleet-staging-modules.txt` | Three explicit staging flags | New code defaults would otherwise change staging behaviour | Staging behaviour unchanged |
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

## Handoffs (not backend; recorded for the owners)

- Fleet web app: switch error handling to Section 63 codes (`authentication_required`,
  `validation_error`, `rate_limit_exceeded`, `downstream_unavailable`, `mfa_required`,
  `invalid_token`, ...); read `error.reason` for the specific case. Then set
  `FLEET_PARTNER_SECTION63_ERROR_CODES=true` on staging.

## Open cross-service items (from W8)

- Fleet must map wallet.entry.posted and wallet.provider_allocation/subwallet/withdrawal events in `/finance/events` before `PAYMENT_WALLET_WALLET_ENTRY_EVENTS_ENABLED` is turned on (sent to W7).
- Fleet asset events must carry the platform vehicle reference (sent to W7).
- Fleet has no ingest route for provider.availability.changed / provider.verification.changed / vehicle.verification.changed (sent to W7); producers follow once it exists.
- Fleet must trust `support-dispute-service` on `/support/events` (sent to W7).
- 60-7 admin emergency restriction / audit export: no Fleet command exists (coordinator).
- Hauling open-marketplace matching does not know a driver's organization, so an organization restriction applies at private execution only.
