# X5 report: Section 66 test traceability (spec 71.8.1)

Branch `fleet-close-x5` (from staging `3c966170`). Scope: every one of the 103 Section 66 IDs has a
named, passing test, or a documented reason it needs infrastructure. Write the missing tests and fix
the product code where a test showed the behaviour was wrong.

## Result

- `services/fleet-partner-service/docs/section66-test-traceability.json`: 103 entries in
  specification order, `{id, scenario, requiredResult, tests[{package,name}], status, note}`.
  - 93 COVERED with tests;
  - 5 COVERED by X1 (WH-001, WH-002, WH-003, MNT-002, ASSET-001), with `tests: []` and note "owner X1". The coordinator fills these at merge;
  - 5 NOT_APPLICABLE_IN_CODE (DR-001, PERF-001, PERF-002, MIG-002, BC-002). Each still lists the in-module tests for the part a test can prove, and points at the new ADR-021.
- 226 test citations. 78 IDs are proven by a new `TestSection66_*` test, about 90 new test functions in total.
- Contract test `internal/masterreleasecontract/section66_traceability_test.go`:
  - `TestSection66TraceabilityCoversEveryIDWithExistingTests` checks the file has exactly the 103 IDs in order and allowed statuses. NOT_APPLICABLE_IN_CODE is allowed only for the five infrastructure-bound IDs, and only with an ADR or runbook path that exists. Every cited test must be a real top-level `func Test...` in the named package, which it checks by parsing `*_test.go` with go/parser. Only the five X1 IDs may have no tests. After the merge, empty `section66PendingOtherStream`.
  - `TestSection66NamedTestsAreTraced` fails when a `TestSection66_<ID>_*` function is not cited for that ID, so the file cannot fall behind the tests. I checked that both tests catch a broken citation.
- The spec's "Required result" column is shifted about two rows on its second and third pages. I matched results to scenarios by meaning; the mapping is in the file. This differs from the brief in one place: WAL-005 (currency mismatch) is "rejected before wallet command", and WAL-007 (offboarding balance) is "controlled access/settlement policy; ledger preserved". Both behaviours are implemented and tested.

## Product defects found by the new tests and fixed

| ID | Defect | Fix |
|---|---|---|
| ROUTE-003 | `section16_wiring.go` set CapacityOK, CargoAllowed, SafetyAllowed, ReservationFree and VehicleEligible all from one `eligible` bool | Each check is now evaluated on its own. New `routes/models/constraints.go` checks capacity against load, stop time windows in sequence and allowed cargo. `PublishRoute` refuses with `route_hard_constraint_violated` and lists the reasons. |
| ROUTE-001 | The version check ran before the fingerprint lookup, so a retried optimization got a conflict | The lookup runs first. The fingerprint now also covers the constraint snapshot. |
| ROUTE-002 | Publishing never compared the plan with its optimization input | Refused with `route_optimization_stale`. |
| ORD-001/002 | An order could not be created with its stops, shipments and packages in one command | `POST /orders` accepts `stops` and `shipments` (with their packages). Everything is created in one transaction, field errors are reported together, and nothing is written on failure. The shipments are created as DRAFT on a DRAFT order. |
| PROOF-001 | The purpose of the Media file was ignored | A PROOF purpose is required, or SIGNATURE for signature proofs. |
| PROOF-002 / SAFE-001 | Proof records and incident evidence had no supersession | New column `supersedes_*`. A record can be superseded once; the original is unchanged. Migration 000142. |
| COMP-001 | Every active requirement for the subject type applied, whatever the service, jurisdiction or asset type | `Requirement.AppliesTo` filters on that context. An unknown context still applies the requirement (fails closed). |
| COMP-002 | A verification revocation event only updated a projection | In the same transaction it now restricts the memberships and assets, cancels their open private assignments, cancels accepted work at the source, and emits reassignment events. |
| ASSET-004 | The compliance sweep marked statuses EXPIRED but never applied a restriction | `RestrictExpiredStatuses` creates exactly one restriction for each expired blocking requirement (`SKIP LOCKED`). |
| WH-004 | Re-confirming a cancelled or no-show appointment ignored overlap, and the lock and overlap errors were swallowed | Dock lock plus an overlap check that excludes the appointment itself, on every move into an active status. Errors are returned. Concurrent overlaps have one winner. |
| FIN-004 | The durable payroll-allocation job never linked entries to their allocation or marked them POSTED | Done in the job. |
| ASN-009 | When the provider or asset became ineligible, accept was refused but the assignment stayed pending until its deadline | 409 `assignment_acceptance_precondition_failed`. In the same step the assignment is cancelled, holds are released and an ELIGIBILITY_LOST reassignment case is opened. If eligibility is unknown (503), the assignment stays pending. |
| ASN-012 | When the source cancelled, the offer was closed but the assignment was left live | The pending assignment, or an accepted one with no trip yet, is cancelled, its holds released, and the provider notified. |
| ASN-013 | Accept called Dispatch inline (`execution:<id>`) while the durable worker also called it (`exec-<id>`), so a timeout could produce two trips | When the durable execution-start store is wired, the worker is the only caller. |
| ASN-003 | Dispatcher and provider locked in opposite orders and deadlocked (40P01, 500) | The dispatcher locks the projection first. |
| ASN-005 | A concurrent replay with the same `clientResponseId` got a 409 | After a conflict the replay is checked again. A decision sent without `expectedVersion` used to be refused; the locked row's version is now used. |
| ASN-004 | A company caller got the generic `forbidden` | `assignment_not_owned_by_provider`, which the catalogue maps to `assignment_response_forbidden`. |
| PROV-003 | The membership and saga were written before identity resolution, so a split identity left a cancelled row behind; Hauling's `matchClassification` was ignored | Identity is resolved first. A conflict returns 409 `provider_identity_conflict` and writes nothing. `split_match` is treated as a conflict. `ambiguous_match` is not, because the shared contract defines it as MATCHED, and changing that is a product decision. |
| WAL-007 | An offboarded provider with money in the sub-wallet could be REMOVED | The membership can go to ENDING but is never REMOVED while it has a balance, an unreadable balance, or an open allocation or withdrawal. The block is `provider_wallet_balance_unsettled` (409). Only reads are made; no wallet command is issued. |
| TRIP-004 | `settlementOrganizationId` was copied from the producer's payload, so it could be NULL or name another tenant | Always the organization that owns the trip. |
| EVT-003 | Marketplace and finance applied any `schemaVersion`; media ignored it | A future version or `.vN` name is quarantined as a FAILED inbox row with `unsupported_schema_version`, which the 000126 trigger turns into a dead-letter row. Counted in the `quarantined` metric. Nothing changes in the domain. |
| EVT-004 | Events derived from a backfilled event went out as live, and webhooks fanned out backfilled events | Derived events inherit the cause, correlation and backfill flag (`events.ContextForInbound`). Webhook fanout skips backfilled events and counts them. |
| JOB-003 | Job errors were only truncated, and there was no dead-letter signal | Errors are redacted. `fleet_partner_job_dead_lettered_total{jobType}` plus an error log. |
| SEC-006 | Provider accept, decline and acknowledge shared the INTERNAL_SERVICE bucket (keyed by gateway IP), so an unrelated burst could block a safety decline | They have their own bucket, still limited to 600/min. |
| SEC-004 | The server-error log line and the outbox `last_error_redacted` only truncated the error | New `redact.Text`, which removes URL credentials, bearer tokens, JWTs, key=value secrets and OTP codes, and cuts long digit runs to their last 4. **Unified:** `jobs.redactMessage` is now a call to `redact.Text`, so there is one implementation. |
| EXP-001 | The worker never re-checked the requester, and a branch-scoped requester got an organization-wide export | The worker checks the requester's current permission and dead-letters with `requester_not_authorized` and no file. The request is pinned to the requester's branch. |
| IMP-001 | Commit never re-checked the validated file fingerprint | `requireValidatedFile` in commit and in the commit worker. |
| IMP-002 | After a resume, the committed count only covered the resumed pass | All rows are counted. |
| IAM-007 | An expired provider invitation was accepted until the worker marked it expired | `provider_invitation_expired`. |

TEN-003: `internal/section66_tenant_scoping_test.go` finds the tenant tables from the migrations. It requires every SQL statement under `internal/features` on those tables to filter on `organization_id` with a parameter or subquery, and every exported repository method to take the organization.
- Exceptions are an explicit allowlist, one entry per statement with a reason code, about 240 entries: cross-tenant workers, auth lookups by hashed token, provider-facing reads, primary-key steps after a scoped read, and gauges.
- A stale allowlist entry also fails the test.
- The primary-key-step and child-of-scoped-parent entries are a static judgement and are not proven per caller.
- `warehouse/repositories/operations.go` `ManifestPackageSnapshot` reads by manifest id with no organization filter. It is allowlisted as a follow-up because warehouse code belongs to X1.

## Release checklist (`docs/release1-master-spec-acceptance.json`)

- 71.8.1 cites the traceability file, the contract test and ADR-021. It stays PASS: every in-code scenario passes, and the infrastructure parts are tracked under the two items below.
- 71.5.5 (backup/PITR against RPO/RTO) and 71.8.3 (capacity against SLOs) are now `PASS_WITH_EXTERNAL_EVIDENCE_PENDING`. Neither has evidence from a production-like environment. I added that status to `allowedStatuses`.
- `TestSection71MachineChecklistIsCompleteAndEvidenceBacked` accepts `PASS_WITH_EXTERNAL_EVIDENCE_PENDING` only for those two items, and only when an ADR is part of the evidence.
- 71.2.3 (runtime role) now cites `scripts/db/runtime-role.sql`; MIG-004 is proven by `TestW3RuntimeRoleIsLeastPrivilege`.
- I re-checked the other 71.x PASS items against the current code and they still hold.

## Migrations, config, events, ADRs

- Migration `000142_proof_evidence_supersession`: nullable self-referencing FKs, plus a partial unique index so a record is superseded at most once. Tip and marker updated in `section30contract/onboarding_migration_test.go`.
- No config fields and no new event names. The new metric names are counters only.
- ADR-021 (`docs/adr/ADR-021-x5-section66-infrastructure-bound-tests.md`): the five infrastructure-bound IDs and the release evidence that closes each of them.
- New error code constant in `internal/platform/errorcodes/errorcodes.go`: `provider_wallet_balance_unsettled`, which falls back to the catalogue code by HTTP status.

## Tests

- On a fresh, fully migrated database (`fleet_test_x5full`), `go build ./...` and `go vet ./...` pass.
- `go test -p 1 -count=1 -timeout 90m ./...`: **107 packages ok, 0 failures** (exit 0). `internal/integration` took 617 s.
- Each sub-area's new and cited tests were also run individually against separate databases (`fleet_test_x5a`..`f`), and all passed with no skips.
- Two cited tests skip on this host and are not cited: `TestBackupAndRestore_RealDisposableDatabase` (needs Docker) and the real-Redis tests.
- `TestSection58_AssetReserveRoute` failed once during a parallel run (it compares times truncated to the second, so ACTIVE vs SCHEDULED). It passed in the full serial run. It may be flaky near a second boundary; X1 owns that area.
- `-race` was not run: there is no C compiler on this host. The Linux CI race job is the gate.
- Only Fleet was touched; no other module changed.

## For the coordinator at merge

- Shared files touched: `internal/app/wiring.go`, `internal/app/section16_wiring.go`, `internal/app/exports_wiring.go`, `internal/events/{outbox.go,stream_consumer.go}`, `internal/jobs/{jobs.go,worker.go}`, `internal/middleware/ratelimit.go`, `internal/platform/{errorcodes,redact,respond,ratelimit,riskregistry}`, `internal/section30contract/onboarding_migration_test.go`, `docs/release1-master-spec-acceptance.json`, `internal/masterreleasecontract/coverage_contract_test.go`, and two existing integration tests (`rows_13_wallet_test.go` and `section58_memberships_test.go`, which now settle the sub-wallet before removal).
- Renumber migration 000142 into the merged sequence and update the marker.
- Fill the five X1 IDs in the traceability file with X1's tests, then empty `section66PendingOtherStream` in `section66_traceability_test.go`.
- The TEN-003 allowlist matches statements exactly. If another stream adds an unscoped tenant query, or adds a filter to an allowlisted one, the test fails and the allowlist must be updated. That failure is intended.
- `TestSection66_DR002_EventReplayAfterRestoreConverges` uses `pg_dump`/`pg_restore` (found via `FLEET_PARTNER_PG_BIN_DIR`, PATH or the default Windows install). It creates and drops a disposable database, skips without the binaries, and takes about 2 minutes.
- Still open, not in X5 scope: `ReconcileCommands` (marketplace inline-call read-back) is never scheduled. The execution-start worker does not apply the acknowledge-before-departure policy. The Redis stream quarantine path is untested here because there is no Redis.
