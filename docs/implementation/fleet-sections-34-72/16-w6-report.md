# W6 report: observability, runbooks, ADRs, CI gates

Branch: `fleet-s34-w6` (base `cac3d38b`). Scope: Section 65, deviation ADRs (57.0,
68/72), Section 71 residue 71.5.2, 71.5.4, 71.8.2, 71.8.5.

## Commits

| Commit | Subject |
| --- | --- |
| `16e98b7b` | feat(observability): opt-in histogram buckets for duration families (shared/go) |
| `80c07164` | feat(fleet): Section 65 probes, metrics, DB spans and OTLP export |
| `b46b9904` | feat(fleet): Section 65.3 alert rules, dashboard and emission gate |
| `5bb6d815` | docs(fleet): Section 65.2 SLOs and 65.5 runbooks |
| `c6b7351d` | docs(fleet): W6 deviation ADRs 007-012 |
| `c846bd19` | ci(fleet): whole-module gofmt, gitleaks secret scan, race job, promtool |
| (this file) | docs: W6 report |

## Rows closed

| Gap | Commit | Files | Tests |
| --- | --- | --- | --- |
| 65.1 `/healthz` | `80c07164` | `internal/app/app.go` (same liveness handler as `/health`, `/live`; both kept) | `TestSection65HealthzIsLivenessOnly` |
| 65.1 `/readyz` degraded state | `80c07164` | `internal/app/probes.go`, `app.go` (`ReadyCheck.NonCritical`, `ReadyCheck.ReadyzOnly`), `cmd/main.go` (event transport, backlogs, retention/integration/execution checks marked non-critical; one readyz-only check per configured downstream client that is degraded while its circuit is OPEN) | `TestSection65ReadyzStates`, `TestSection65ReadyUnchangedByReadyzOnlyChecks` |
| 65.1 `/version` | `80c07164` | `probes.go` (`ResolveBuildInfo`), `database.CurrentSchemaVersion`, config `BuildVersion/BuildCommit/BuildTime`, Dockerfile ARG/ENV | `TestSection65VersionReportsSchemaVersion` (real DB), `TestSection65VersionWithoutSchemaSource`, `TestSection65ResolveBuildInfoPrefersConfig` |
| 65.1 dependency status | `80c07164` | `internal/platformclients/dependencies.go` (per-service registry: configured, worst circuit state, last error class, last error/success time; no URLs/secrets), route `GET /internal/fleet-partner/v1/status/dependencies` (path per ADR-010), riskregistry, route coverage, OpenAPI | `TestDependenciesReportCircuitErrorAndSuccessWithoutSecrets`, `TestSection65DependencyStatusRequiresServiceAuth`, `TestSection65OpenAPIProbesAndDependencyStatus`, `TestRouteRiskRegistry_CoversEveryMountedRoute` |
| 65.2 SLO document | `5bb6d815` | `services/fleet-partner-service/docs/section65-slos.md` | measured metrics pinned by `TestFleetAlertRulesParseAndReferenceEmittedMetrics` |
| 65.2 histogram buckets | `16e98b7b`, `80c07164` | `shared/go/observability.SetDurationBuckets`; `internal/observability.NewMetrics` registers buckets for HTTP, DB, span, client, source command, webhook and assignment latency | `TestDurationBucketsAreCumulative`, `TestDurationWithoutBucketsRendersUnchanged`, `TestRequestLoggerCountsSecurityDenials` |
| 65.3 DB query duration by operation | `80c07164` | `internal/platform/tracing/dbtracer.go` (pgx `QueryTracer`), `database.PoolOptions.Tracer`, wired in both binaries | `TestDBTracerRecordsMetricsAndSampledSpan`, `TestSQLOperation`, `TestSection65_PoolTracerRecordsQueryDuration` (real DB) |
| 65.3 outbox by event family, inbox lag/gap/duplicates, jobs by type/status, expired leases, wallet reconciliation by status/currency, projection freshness by type, imports/exports/reports, compliance/maintenance backlog, notification intents | `80c07164`, `b46b9904` | `internal/observability/durable.go` (DB-derived families, replaced atomically every `FLEET_PARTNER_DURABLE_METRICS_INTERVAL`), `internal/events/inbox_metrics.go` + `inbox.go` (`fleet_partner_inbox_deliveries_total{consumer,result}`) | `TestSection65_DurableGaugeQueriesRunAgainstRealSchema` (every query against the real schema), `TestSection65_InboxDeliveriesCounted` |
| 65.3 assignment response latency/outcomes by service type | `80c07164` | `features/marketplace/usecases/response_metrics.go`, calls in accept/decline/expiry | `TestObserveAssignmentResponseRecordsLatencyByServiceType` |
| 65.3 security denials by reason family | `80c07164` | `internal/middleware/request_context.go` (`SecurityDenialFamily`, `fleet_partner_security_denials_total{reason_family,route_class}`) | `TestSecurityDenialFamily`, `TestRequestLoggerCountsSecurityDenials` |
| 65.3 Go runtime collector | `80c07164` | `internal/observability/runtime.go` (goroutines, heap, sys, GC, open fds on Linux) | covered by the emission gate |
| 65.3 / 71.5.2 alert rules + dashboard | `b46b9904` | `deploy/monitoring/fleet/alerts.rules.yml`, `dashboard.json` | `TestFleetAlertRulesParseAndReferenceEmittedMetrics`, `TestFleetDashboardReferencesEmittedMetrics`, `TestCheckerRejectsUnknownMetric`; CI `promtool check rules` |
| 65.4 logs: route template, actor type, resource type/id | `80c07164` | `middleware.go` RequestLogger (`route`, `actorType` for every request incl. corporate/anonymous/customer-link/api-client, `resourceType`/`resourceId` from the route's last identifier parameter) | `TestResourceFromRoute` |
| 65.4 DB spans, server spans, OTLP exporter | `80c07164` | `tracing/export.go`, `tracing/otlp.go` (OTLP/HTTP JSON, stdlib only, honours `OTEL_EXPORTER_OTLP_ENDPOINT` / `_TRACES_ENDPOINT` / `_HEADERS`), server span per request in `middleware.Tracing` (now a child of the caller's span), `Context.ParentSpanID` | `TestOTLPExporterPostsJSON`, `TestOTLPExporterDropsWhenQueueFullAndOnFailure`, `TestStartSpanExportsWithParent`, `TestChildSpanRecordsParent`, `TestTracesEndpointAndValidation`, `TestSection65OTLPEndpointResolution` |
| 65.5 / 71.5.4 runbooks | `5bb6d815` | `docs/runbooks/`: mass-notification-failure, cross-tenant-suspicion, compromised-organization-user-or-api-key, unsafe-asset-reported, object-storage-media-outage, database-unavailable, event-consumer-lag-or-gap, source-execution-unknown, wallet-discrepancy, worker-dead-letter-growth, bad-deployment-or-migration, regional-disaster, dependency-circuit-open. Routes, flags and metrics named were checked against the registry, config and source. | every alert's runbook must exist (emission gate test) |
| 57.0 IDs/archived_at ADR | `c6b7351d` | ADR-007 | - |
| 68/72 deviations without ADRs (env naming, JWT model) and 71.8.5 | `c6b7351d` | ADR-008 (env names; references W1's `Config.Section67`, commit 13231679), ADR-009 (HS256 tokens vs JWKS; W5 adds iss/aud/nbf), ADR-010 (route-class paths incl. status path), ADR-011 (observability implementation), ADR-012 (Section 35 layout: no seeds/.air.toml) | - |
| 71.8.2 full gofmt, secret scan, `-race` | `c846bd19` | `.github/workflows/section31-mandatory.yml`: whole-module gofmt step, promtool, pinned gitleaks v8.21.2 step with `services/fleet-partner-service/.gitleaks.toml`, new `fleet-race` job required by `acceptance`. Three pre-existing unformatted auth files formatted. | gitleaks v8.21.2 run locally over the module: no leaks with the config (3 findings without it, all `Idempotency-Key` test values) |

## Rows not closed / notes

- **57.2 provider availability projection ADR** (listed under 68/72): owned by W3
  ("Needs ADR or table"); not written here to avoid contradicting W3's choice.
- **`-race`**: not runnable on this Windows host (no C compiler). The CI job is added and
  runs on Linux; it has not been executed in this session.
- **promtool / gitleaks in CI**: promtool not available locally (rules validated by the Go
  test); gitleaks was executed locally (v8.21.2 built with `go install`).
- The dedicated worker binary still exposes no `/metrics`; durable families are published
  from the API process (ADR-011).
- ADR numbers 007-012 were the next free numbers at the base commit; other streams may pick
  the same numbers - file names carry `w6` so they do not collide on disk, but the
  coordinator may want to renumber at merge.

## Changes outside fleet-partner-service

| File | What | Why | Compatibility |
| --- | --- | --- | --- |
| `shared/go/observability/metrics.go` (+test) | `SetDurationBuckets`, `DefaultLatencyBuckets`, `GaugeValue`, `DurationCount` | P95 needs histograms | Additive: families without registered buckets render byte-identically (tested). `go test ./...` in shared/go passes; customer, dispatch, hauling, taxi, media, notification and vendor services build. |
| `.github/workflows/section31-mandatory.yml` | new steps/job described above | 71.8.2 | No gate removed or weakened; acceptance job now also requires `fleet-race`. |
| `deploy/monitoring/fleet/` | alert rules and dashboard | 65.3 | new files |

## Config variables added (W6 block at end of `Config` / `Load()`)

`BUILD_VERSION`, `BUILD_COMMIT`, `BUILD_TIME`, `OTEL_EXPORTER_OTLP_ENDPOINT`,
`OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`, `OTEL_EXPORTER_OTLP_HEADERS`
(resolved into `OTLPTracesEndpoint`/`OTLPHeaders`), `FLEET_PARTNER_DURABLE_METRICS_INTERVAL`
(default 30s, minimum 5s). All in `.env.example`. Dockerfile: `ARG BUILD_COMMIT` (defaults to
`BUILD_COMMIT_SHA`, so existing pipelines keep working) and runtime `ENV BUILD_*`.

## Migrations added

None (reserved range 000160-000164 unused).

## Test results

Database: `fleet_test_w6` on the 55432 cluster (migrated with `go run ./cmd/test-migrate`).

- `gofmt -l` over the whole Fleet module (LF snapshot via `git archive`): clean.
- `go vet ./...` and `go build ./...` (Fleet): clean.
- `go test -p 1 -count=1 ./...` (Fleet): 99 packages ok, 0 failing except
  `internal/integration`, which hit Go's default 10-minute package timeout in that run
  (the suite needs ~14 minutes on this host; CI passes `-timeout=1200s`). One test in it,
  `TestServiceCatalog_LifecycleAndTaxiFailClosed`, failed with
  `connect test database: context deadline exceeded` - a connection timeout on the shared
  cluster, not an assertion.
- Rerun `go test -p 1 -count=1 -timeout=45m ./internal/integration/`:
  **ok (818.9s)**, all tests pass including the new `TestSection65_*`.
- `shared/go`: `go vet ./observability`, `go test ./...` pass.
- Builds of the other services importing `shared/go/observability` (customer, dispatch,
  hauling, taxi, media, notification, vendor): all pass.
- `-race`: not available here (no C compiler); added as the Linux CI job `fleet-race`.
