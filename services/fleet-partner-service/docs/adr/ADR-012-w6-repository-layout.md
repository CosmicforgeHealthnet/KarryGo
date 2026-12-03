# ADR-012 (W6): Repository layout deviations (Section 35)

- Status: PROPOSED (W6, 2026-12-03)
- Affected specification: Section 35 (service layout)

## Context

Section 35 lists a `seeds/` directory and an `.air.toml` live-reload file. Fleet has
neither.

## Decision

- Platform catalogue data (permissions, system role templates, error and reason
  catalogues) is seeded by migrations, so a fresh database and a migrated production
  database hold identical catalogues and the test harness can restore them from the
  migrations themselves (`restoreCatalogueFromMigrations`). There is no tenant demo
  data to seed; development data is created through the API.
- Live reload is a developer preference outside the service contract; `go run ./cmd`
  is the documented local run (`docs/local-development.md`).

## Consequences

- No `seeds/` directory or `.air.toml`; reviewers check catalogue changes in migrations.
- Rollback: not applicable.
