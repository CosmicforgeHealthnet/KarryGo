# ADR-008 (W6): Environment variable names (Section 67)

- Status: PROPOSED (W6, 2026-12-03)
- Affected specification: Section 67 (environment contract), 68 (rollout)

## Context

Section 67 lists unprefixed variable names (`DATABASE_URL`, `DB_MAX_CONNS`,
`WALLET_SERVICE_URL`, `FEATURE_*`, ...). Fleet predates it and reads
`FLEET_PARTNER_*`, `FLEET_*` and a few unprefixed names (`MIGRATION`,
`ORDERS_ENABLED` ...). Deployment manifests (`deploy/platform`), the staging modules
file, the bootstrap scripts, `.env.example` and the configuration docs use those names.

## Decision

1. The existing names stay authoritative and documented.
2. Every Section 67 name is accepted as an alias (coordinator W1, staging commit
   13231679, `internal/config/section67.go`): when both are set, the Section 67 name
   wins; integer-second legacy values convert from Go durations; unknown or unsafe
   values (`PROVIDER_COMMERCIAL_FIELDS_ENABLED=true`, an unknown
   `PRICING_ENGINE_MODE`, `SERVICE_NAME` / `PUBLIC_BASE_PATH` /
   `INTERNAL_BASE_PATH` other than the fixed values) refuse startup.
3. Names with an established cross-vendor meaning are used as-is, not prefixed:
   `BUILD_VERSION`, `BUILD_COMMIT`, `BUILD_TIME` (W6, reported by `GET /version`)
   and the OpenTelemetry variables `OTEL_EXPORTER_OTLP_ENDPOINT`,
   `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`, `OTEL_EXPORTER_OTLP_HEADERS` (W6).

## Rationale

Renaming would break every deployed environment at once and gives no behaviour. The
alias layer lets an operator following the specification configure Fleet with the
spec names today, while existing environments keep working unchanged.

## Consequences

- Two names can configure one setting; the precedence above is tested by
  `internal/config/section67_test.go` (staging commit 13231679).
- New settings added after Section 67 take the spec name when one exists.
- Rollback: remove the alias (the legacy name always worked).
