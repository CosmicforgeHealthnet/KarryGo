# ADR-011 (W6): Observability implementation choices (Section 65)

- Status: PROPOSED (W6, 2026-12-03)
- Affected specification: Sections 65.1-65.4

## Decisions

1. **Metrics registry.** Fleet keeps the dependency-free registry in
   `shared/go/observability` (Prometheus text exposition, no client library).
   Histograms were added to it as an opt-in (`SetDurationBuckets`); families without
   buckets render exactly as before, so other services are unaffected. The exposition
   carries no `# HELP`/`# TYPE` lines (untyped samples); Prometheus ingests them and
   `histogram_quantile` works on the `_bucket{le}` series. Counters keep the
   `_total` naming convention.
2. **Durable gauges.** Backlog, lag, freshness, reconciliation and data-job families
   are recomputed from PostgreSQL every `FLEET_PARTNER_DURABLE_METRICS_INTERVAL`
   (`internal/observability/durable.go`) rather than counted in process, so every
   replica reports the same authoritative number and a drained backlog disappears.
   They are published by the API process, which serves `/metrics`; the dedicated
   worker binary exposes no metrics endpoint (its database tracer still logs slow
   statements).
3. **Tracing export.** Spans are exported with a small OTLP/HTTP JSON exporter
   (`internal/platform/tracing/otlp.go`) instead of the OpenTelemetry SDK, honouring the
   standard `OTEL_EXPORTER_OTLP_*` variables. Only sampled spans are exported
   (`FLEET_PARTNER_TRACE_SAMPLE_RATE`), the queue is bounded and drops rather than
   blocks, and a collector outage loses spans, never requests. Server spans (one per
   request), outbound client spans and database spans (`db.<operation>`, never SQL text)
   are produced.
4. **Readiness.** `/ready` keeps its fail-closed behaviour (any evaluated check failing is
   503) for existing orchestrator probes. `/readyz` classifies checks: critical
   (database, migrations, required Redis, audit persistence, registries, credential
   scoping) fail with 503; non-critical (event transport, backlog thresholds,
   downstream circuits such as the wallet, optional integrations, the in-process worker)
   answer 200 `degraded`.
5. **Labels.** All labels are bounded (route template, operation verb, event family,
   consumer, job type, status, currency, projection type, service type, reason family).
   Identifiers go only to logs and spans (`resourceType`/`resourceId`, `actorId`).

## Rationale

The SDK and client library would add a large dependency tree for behaviour a few
hundred lines deliver; every dependency is a supply-chain and vulnerability-scan cost
(the CI runs `govulncheck` on every module).

## Consequences

- Exemplars, native histograms and OTLP metrics export are not available.
- Switching to the official libraries later is local to `shared/go/observability` and
  `internal/platform/tracing`; call sites do not change.
