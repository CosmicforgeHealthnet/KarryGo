# ADR-021 (X5): Section 66 scenarios that cannot be proven inside the Fleet module

- Status: PROPOSED (work stream X5, 2026-12-04)
- Affected specification: Sections 66, 71.8.1, 71.8.3, 71.5.5

## Context

Spec 71.8.1 requires every Section 66 scenario to exist and pass. The traceability file
`docs/section66-test-traceability.json` maps each of the 103 IDs to the Go tests that prove it,
and `internal/masterreleasecontract` checks the file. A few scenarios need infrastructure, data or
another repository's suite that a `go test ./...` run of this module cannot provide:

| ID | Needs | What the module does prove |
|---|---|---|
| DR-001 | Point-in-time recovery of a managed PostgreSQL cluster into an isolated environment | `TestSection66_DR002_EventReplayAfterRestoreConverges` takes a real `pg_dump`, restores it into a new disposable database and replays events from before the backup point (skips when the PostgreSQL client binaries are absent); `TestBackupAndRestore_RealDisposableDatabase` does the same with Docker |
| PERF-001 | Peak concurrent organizations/providers against production-sized hardware | Development-machine capacity tests prove "no duplicate winner" under concurrency and record latency |
| PERF-002 | A large active fleet and location stream against production-sized hardware | Development-machine control-tower capacity profiles |
| MIG-002 | A copy of the real staging baseline | `TestMigrationReplay_ExistingDataSurvivesUpgrade` replays the migrations over synthetic baseline data |
| BC-002 | The customer app and the customer/dispatch/taxi/hauling booking suites, which live in other modules | Fleet adds no field to customer booking contracts; the other services' suites run in CI (`.github/workflows/section31-mandatory.yml`) |

## Decision

These IDs carry `"status": "NOT_APPLICABLE_IN_CODE"` in the traceability file, still list the in-module
tests that cover the part a module test can prove, and reference this ADR. The infrastructure part is
executed as release evidence:

1. DR-001: run `docs/runbooks/database-unavailable.md` and `docs/runbooks/regional-disaster.md` against a
   PITR restore in staging; record RPO/RTO in `docs/section29-disaster-recovery.md`.
2. PERF-001/PERF-002: run the capacity profiles against a production-like staging environment and record
   the SLO comparison against `docs/section65-slos.md`.
3. MIG-002: run `docs/runbooks/bad-deployment-or-migration.md` against a restored staging copy before the
   release migration.
4. BC-002: the CI workflow's customer, dispatch, taxi and hauling suites are the evidence.

## Consequences

The release checklist item 71.8.1 cites the traceability file; items whose PASS depends on the
infrastructure evidence above (71.5.5, 71.8.3) are marked as needing external evidence until a person
records it. No scenario is dropped: each one is either proven by a named test or by named release evidence.
