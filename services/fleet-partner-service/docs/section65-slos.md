# Section 65.2: service level objectives for fleet-partner-service

Every objective is measured only from metrics the service emits on its protected
`GET /metrics` scrape (see `deploy/monitoring/fleet/alerts.rules.yml` and
`dashboard.json`; `internal/observability/monitoring_rules_test.go` fails the build if
a rule or panel references a metric the service does not emit). Window: rolling 30
days unless stated. Targets are the initial commitment for Release 1; they are reviewed
after the first 30 days of production data.

## Objectives

| # | SLI | Target | Measurement (PromQL) |
| --- | --- | --- | --- |
| A1 | API availability: share of requests not answered 5xx | 99.9% | `1 - sum(rate(fleet_partner_http_requests_total{status="5xx"}[30d])) / sum(rate(fleet_partner_http_requests_total[30d]))` |
| L1 | API latency P95 (all routes) | < 500 ms | `histogram_quantile(0.95, sum by (le) (rate(fleet_partner_http_request_duration_seconds_bucket[5m])))` measured per 5m window; objective met when 99% of 5m windows comply |
| L2 | API latency P99 (all routes) | < 2 s | same with 0.99 |
| D1 | Database statement P95 per operation | < 250 ms | `histogram_quantile(0.95, sum by (le, operation) (rate(fleet_partner_db_query_duration_seconds_bucket[5m])))` |
| E1 | Event publication delay: oldest pending outbox event | < 30 s (warning), never > 2 min | `max(fleet_partner_outbox_oldest_pending_age_by_family_seconds)` |
| E2 | Event consumption: oldest unprocessed inbox event | < 5 min | `max(fleet_partner_inbox_oldest_unprocessed_age_seconds)` |
| E3 | Source-version gaps open longer than 10 min | 0 | `sum(fleet_partner_inbox_open_gaps)`, `sum(fleet_partner_sync_projection_gaps{state="GAP"})` |
| W1 | Due durable jobs waiting | < 15 min | `max(fleet_partner_jobs_oldest_due_age_seconds)` |
| W2 | Expired leases persisting > 10 min | 0 | `sum(fleet_partner_jobs_expired_leases) + sum(fleet_partner_outbox_expired_leases)` |
| F1 | Unresolved wallet divergence older than 15 min | 0 | `sum(fleet_partner_wallet_reconciliation{status=~"UNKNOWN\|DEAD_LETTER"}) + sum(fleet_partner_wallet_reconciliation{freshness="GAP_DETECTED"})` |
| P1 | Projection rows not current for > 15 min | 0 per projection type | `max by (projection_type) (fleet_partner_projection_oldest_stale_age_seconds)` |
| M1 | Assignment response latency P95 (informational, per service type) | tracked, no target in Release 1 | `histogram_quantile(0.95, sum by (le, service_type) (rate(fleet_partner_assignment_response_latency_seconds_bucket[1h])))` |

Excluded from A1/L1/L2: `/health`, `/live`, `/healthz`, `/ready`, `/readyz`, `/version`
and `/metrics` are cheap probes that would flatter the ratio; dashboards that need the
exclusion use `route!~"/health|/live|/healthz|/ready|/readyz|/version|/metrics"`.
4xx responses are client outcomes and do not consume the availability budget; a rising
`fleet_partner_security_denials_total` is watched separately (`FleetSecurityDenialAnomaly`).

## Error budget

A1 at 99.9% allows 0.1% of requests (about 43 minutes of full outage) per 30 days.

Alerting uses multi-window, multi-burn-rate rules:

| Alert | Burn rate | Windows | Budget consumed if sustained | Severity |
| --- | --- | --- | --- | --- |
| `FleetHTTP5xxFastBurn` | 14.4x | 5m and 1h | 2% in 1 hour | critical (page) |
| `FleetHTTP5xxSlowBurn` | 6x | 30m and 6h | 5% in 6 hours | warning (ticket) |

## Error-budget policy

1. **Budget healthy (> 50% left):** normal release cadence.
2. **Budget below 50%:** every release needs a named rollback owner and runs the
   `bad-deployment-or-migration.md` verification; risky changes ship behind a flag
   defaulting off.
3. **Budget exhausted:** feature releases stop for the service until the 30-day window
   recovers above 25%; only reliability fixes, security fixes and rollbacks ship. The
   incident review must name the budget-consuming cause and its fix.
4. **A single incident consuming > 20% of the budget** requires a written post-incident
   review within five working days regardless of the remaining budget.
5. Latency (L1/L2), event (E1-E3), worker (W1/W2), finance (F1) and projection (P1)
   objectives page or ticket through their alerts; a breach of F1 is always treated as
   a critical incident (`wallet-discrepancy.md`) because it concerns money.

## Runbooks

`docs/runbooks/`: `database-unavailable.md`, `event-consumer-lag-or-gap.md`,
`worker-dead-letter-growth.md`, `source-execution-unknown.md`, `wallet-discrepancy.md`,
`bad-deployment-or-migration.md`, `regional-disaster.md`, `mass-notification-failure.md`,
`cross-tenant-suspicion.md`, `compromised-organization-user-or-api-key.md`,
`unsafe-asset-reported.md`, `object-storage-media-outage.md`, `dependency-circuit-open.md`.
