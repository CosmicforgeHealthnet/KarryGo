# Fleet Sections 34-72: closure report

Written 2026-12-04 against `staging` after the X6/X7 merges. This closes the work started by
`00-gap-register.md`. Detail lives in `01-change-log.md` (every change, including every
change outside `fleet-partner-service`) and in the stream reports `12`-`18` (W2-W8) and
`21`-`27` (X1-X7).

## Outcome

Every gap in the register that can be closed in backend code is closed. What remains open
needs either infrastructure that does not exist on a development machine, an operator or
product decision, or a client-side change. Those items are listed below with the reason
and the owner. None of them is a code defect that is known and unfixed.

- Fleet migrations run through `000151_proof_evidence_supersession`, numbered with no gaps.
- 932 served routes. Every one is in riskregistry, has an object-authorization
  declaration, and is documented in OpenAPI with a permission and Section 63 error
  examples (enforced by `internal/masterreleasecontract/openapi_coverage_test.go`).
- All 103 Section 66 IDs are traced in `services/fleet-partner-service/docs/section66-test-traceability.json`:
  98 by tests, 5 infrastructure-bound with ADR-021.
- Section 61: 271 of the 289 catalogue names are produced. 15 have no Fleet state change and are
  recorded in ADR-019. The rest are covered by payload-qualified names.

## Final verification

Full Fleet suite on a freshly migrated database (`fleet_test_merged7`, PostgreSQL 18 on
127.0.0.1:55432), `go test -p 1 -count=1 ./...`:

**107 packages ok, 0 failures** (exit 0). Packages with no test files are excluded. The integration package ran
in about 23 minutes. An earlier attempt failed partway because the host disk filled up
("No space left on device" and connection timeouts). After freeing space the same tree
passed completely, including the one test from that run that was not obviously
disk-related (`TestExpiredDecisionDoesNotAuthorize`).

Other modules changed in the closing round were tested by their streams on their own
databases. X4 covered shared/go, hauling, dispatch, taxi, verification-compliance and
notification. X6 covered dispatch and hauling (all pass) and taxi, where 44 of 45 packages pass.
The one taxi failure is the clock-sensitive
`TestOperationalState_ListHistoryReturnsOnlyRowsInHalfOpenWindow`, already listed in CLAUDE.md as
flaky; it passed on rerun. None of those modules changed after their stream tested them.

`gofmt`, `go vet` and `go build` are clean for every touched module.

## Section 71 checklist

Status is the one recorded in `services/fleet-partner-service/docs/release1-master-spec-acceptance.json`.

| Item | Status | Note |
|---|---|---|
| 71.1.1-71.1.5 scope and architecture | PASS | Provider accept/decline on every offer; no cross-service DB access; no unapproved formulas |
| 71.2.1-71.2.5 data and migrations | PASS | Fresh apply, replay, rollback and reapply; runtime role cannot run DDL or touch append-only rows; static tenant-scope test over every tenant table |
| 71.3.1 OpenAPI | PASS | Closed by X7, plus the coordinator's objectauth fix |
| 71.3.2-71.3.5 validation, visibility, provider DTOs, step-up | PASS | |
| 71.4.1-71.4.5 integrations and events | PASS | 60-2 producers complete (X4 + X6) |
| 71.5.1-71.5.3 workers | PASS | Marketplace command read-back is now a durable job (X6) |
| 71.5.4 runbooks | PASS (documented) | Runbooks exist and can be run in staging. **They have not been run in staging yet**, which is an operator task |
| 71.5.5 backup restore / replay vs RPO/RTO | PASS_WITH_EXTERNAL_EVIDENCE_PENDING | Needs a real point-in-time recovery drill and approved RPO/RTO figures |
| 71.6.1-71.6.5 security and privacy | PASS (code) | Envelope encryption works with the local key provider. Production KMS keys and rotation are a deployment task |
| 71.7.1-71.7.2, 71.7.4-71.7.5 safety and finance | PASS | |
| 71.7.3 return to service | PASS | Segregation of duties added in this round: the work-order completer cannot release the asset |
| 71.8.1 Section 66 and suites | PASS | See Final verification above |
| 71.8.2 fmt/vet/build/race/scans | PASS (CI) | `-race` needs cgo and cannot run on this Windows host. The required Linux race job in `section31-mandatory.yml` covers it |
| 71.8.3 performance | PASS_WITH_EXTERNAL_EVIDENCE_PENDING | Needs load results from a production-sized environment |
| 71.8.4 flags and rollout | PASS | Every new flag defaults off |
| 71.8.5 open risks | PASS | This report and ADR-001/002/019/021 |

## Open items that code cannot close

| Item | Why it is open | Owner |
|---|---|---|
| Point-in-time recovery drill, RPO/RTO sign-off (71.5.5) | Needs production-like backups and approved targets | Platform operations |
| Performance and load evidence (71.8.3) | Needs a production-sized environment | Platform operations |
| Runbooks exercised in staging (71.5.4) | Operator exercise | Operations |
| `-race` run (71.8.2) | No C compiler on the development host; runs in CI | CI |
| Production KMS keys and rotation | Deployment configuration | Platform security |
| General-availability sign-off | Release governance | Product / release owner |
| Fleet web app adopting Section 63 error codes | Frontend change (out of scope here) | Fleet web team |
| Live end-to-end journeys in staging | Need the Gmail connector authorized and HQ admin operators provisioned. (Dispatch migrations 070-081 were already applied on staging on 2026-12-03 by the automatic forward-migration deploy, origin/staging 86225fe5 and 25b85365, so no reviewer approval is needed.) | Owner actions |
| Work-order approval threshold (NGN 500,000) | Section 58.8 requires a cost threshold but gives no figure. NGN 500,000 is a placeholder default chosen in W2; set the real value with `FLEET_PARTNER_WORK_ORDER_APPROVAL_THRESHOLD_MINOR` (kobo) | Product |
| 15 catalogue events with no Fleet state change | No Fleet state change exists to emit them from (ADR-019) | Product, if those flows are wanted |
| Realtime hub is per replica | notification-service holds websocket connections in memory; scaling it out needs a shared fan-out | notification-service owners |

## Known, harmless inconsistencies left as they are

- The CRM customer-token quotation routes are keyed in riskregistry and objectauth under
  `/fleet-partner/v1/quotations/...` but served under `/fleet-partner/public/v1`. The public
  group runs no registry rate limiter (the handler limits token attempts itself), so this
  has no runtime effect. The OpenAPI documents use the served path.
- Section 17/18 OpenAPI documents declare the server `/api/v1/corporate/fleet`, which is not
  a Fleet prefix. The coverage test reads it as the corporate prefix.

## Repository state

All work is committed on local `staging` and has **not** been pushed. `origin/staging` has
moved on with commits made elsewhere. Integrating them needs a merge or rebase before any
push, and should be checked against this round's migration numbers (000142-000150).

Update (merge of `origin/staging`): the shared branch added `000107_driver_chat_permission`,
which is already applied on staging. The local Fleet migrations 000107-000150 were renumbered
+1 to 000108-000151, so this round's migrations are now 000143-000151.
