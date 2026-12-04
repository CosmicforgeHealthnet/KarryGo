# Runbook: bad deployment or migration

## Signals

- `FleetHTTP5xxFastBurn` / `FleetHTTP5xxSlowBurn` shortly after a rollout.
- `GET /version` shows the new `commit` / `version`; `schemaVersion` is the highest applied
  migration - compare with the release notes.
- `/ready` and `/readyz` report `migrations` unavailable when the binary expects a migration the
  database does not have (a replica on stale schema never takes traffic).
- Crash loops: `/healthz` failing, pod restarts.

## Decide within 10 minutes: roll back the binary

1. Identify the previous image by commit (`GET /version` on a healthy pod, deploy history).
2. Roll back the deployment to it. Migrations are additive and backward compatible
   (`docs/section30-database-migrations-backward-compatibility.md`), so the previous binary runs
   against the newer schema - **roll back the binary first, never the schema first.**
3. Configuration-only regressions: revert the environment change (`docs/rollback.md`,
   "Configuration rollback"); every risky feature has a flag or kill switch.

## Migration failure

- A failed migration aborts startup when `MIGRATION=true` (the transaction rolls back; the
  version row is not written). Fix forward with a new migration; do not edit an already-applied migration file
  (`internal/platform/migrationlint` classifies new migrations; applied ones are history).
- Down migrations exist for every up file but drop data; use `go run ./cmd/test-migrate` style
  rollback only on disposable databases. Production schema rollback requires a restore
  decision - see `regional-disaster.md`.

## Verify

5xx ratio back under the SLO burn threshold, `/readyz` `ready`, `GET /version` shows the intended
commit on every replica.
