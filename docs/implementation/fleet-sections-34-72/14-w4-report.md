# W4 report: remaining Section 59 routes

Branch `fleet-s34-w4`, base `cac3d38b`. Service: `services/fleet-partner-service`.
All five W4 rows of the Section 59 table in `00-gap-register.md` are closed.

## Rows closed

| Gap row | Commit | Main files | Tests |
|---|---|---|---|
| POST /allocations/{id}/cancel | `4efc7a47` | `features/companywallet/usecases/allocations.go` (`CancelAllocation`), `usecases/workers.go` (claim before submit), `repositories/repository.go` (`CancelAllocation`), `http/handlers.go`, migration `000140` | `internal/integration/w4_allocation_cancel_test.go`: `TestW4AllocationCancel_RequesterCancelsBeforeSubmission`, `TestW4AllocationCancel_PendingApprovalAndAuthority`, `TestW4AllocationCancel_RefusedOnceSubmittedUnknownOrTerminal`, `TestW4AllocationCancel_HTTP` |
| POST /inspections/{id}/items | `25cf71f0` | `features/inspections/usecases/items.go` (`RecordItems`), `usecases/service.go` (completion merges recorded items), `models/models.go` (`ItemRecord`, `MergeAnswers`), `repositories/repository.go`, migration `000141` | `w4_inspection_items_test.go`: `TestW4InspectionItems_RecordIncrementallyThenComplete`, `TestW4InspectionItems_RecordedCriticalFailureBlocksAsset` |
| POST /inventory-items (and GET) | `80873be4` | `features/warehouse/{models,repositories,usecases,http}/item_definitions.go`, receiving rules in `usecases/service.go` (`Receipt`) and `usecases/inbound_outbound.go` (`CreateWarehouseReceipt`, `receiveLine`), migration `000142` | `w4_inventory_items_test.go`: `TestW4InventoryItemMaster` |
| POST /contracts/{id}/amendments | `af30e7f2` | `features/crm/usecases/contract_amendments.go`, `repositories/contract_amendments.go`, `http/handlers_amendments.go`, `http/manifest.go`, `docs/openapi/generate.go`, migration `000143` | `w4_contract_amendments_test.go`: `TestW4ContractAmendment_CreateAndActivateNewVersion`, `TestW4ContractAmendment_ApprovalGatesActivation`, `TestW4ContractAmendment_HTTP` |
| GET /provider-performance | `72b53412` | `features/workforce/usecases/performance.go` (`OrganizationPerformance`), `models/performance.go` (`ExplainRecord`, `Summarize`), `repositories/repository.go` (`PerformanceMembers`, `AssignmentRecordsForMembers`), `http/handlers.go` | `w4_provider_performance_test.go`: `TestW4ProviderPerformance_OrganizationSummary` |

Every new tenant route is in `internal/platform/riskregistry/registry.go`; GET collections are in
`internal/platform/queryallow/registry.go`; manifest routes appear in their section OpenAPI file
(`section14-crm`, `section17-workforce-training`, `section18-assets-maintenance`,
`section21-warehouse-fulfilment`) and the route-count contract tests were updated. The cancel route
belongs to a manifestless package, so it was also added to `objectauth` and the hand list in
`section28contract/route_coverage_test.go`.

### What each route does

**POST /allocations/{id}/cancel** (`wallet.provider_allocations.create`; cancelling somebody else's
request also needs `wallet.provider_allocations.approve`). Allowed only from DRAFT, PENDING_APPROVAL or
APPROVED (ready, not yet claimed). Refused with 409 from SUBMISSION_PENDING, PROCESSING, UNKNOWN,
RECONCILING, FAILED_RETRYABLE and every terminal state. `reason` required; optional `expectedVersion`.
A repeat on a cancelled allocation returns it unchanged (idempotent, no second event). Writes history
(`CANCELLED_BY_REQUESTER` / `CANCELLED_BY_APPROVER`), audit `wallet.provider_allocation.cancelled`,
outbox `organization.provider_allocation.cancelled.v1`. CANCELLED is terminal, frees the business
purpose (partial unique index and duplicate check), and is hidden from provider statements.
Race safety: the worker used to submit APPROVED instructions to Wallet without changing their state
first, so a cancel could have landed while a submission was in flight. The worker now moves an APPROVED
instruction to SUBMISSION_PENDING (version-guarded, with history) before calling Wallet; a cancel that
loses the race gets 409, and a worker that loses it skips the instruction. Resubmission of a
SUBMISSION_PENDING instruction after a crash uses the same Wallet idempotency key. Dead-letter counting
uses the pre-claim version so the extra transition does not shorten the retry budget.

**POST /inspections/{id}/items** (`inspections.manage`, idempotent). Body `{expectedVersion?, items:[{itemCode,
passed, advisory, evidenceMediaIds, note}]}`; 1-200 items, codes must belong to the template and appear
once, `passed` required, evidence validated with Media. Upsert per (inspection, item code) in
`fleet_partner_inspection_item_records` (UNIQUE), each write bumps the item and the inspection version;
event `inspection.item_recorded.v1` + audit. Refused (409) once the inspection is not DRAFT/IN_PROGRESS,
and a trigger refuses any insert/update/delete of recorded items of a closed inspection. Completion now
evaluates recorded items plus the answers in its body (body wins per item code); because recording bumps
the inspection version, a completion prepared against an older item set fails its expected version.

**POST/GET /inventory-items, GET /inventory-items/{id}** (`warehouse_inventory.manage_items` - new
permission, granted to owner and operations - / `warehouse_inventory.read`). Item master
`fleet_partner_inventory_item_definitions`: owner type + owner reference (the customer), SKU unique per
organization and owner, name, description, `itemType`, unit, `lotTracking`, `serialTracking`,
`expiryTracking`, `handlingRules` (JSON object), status ACTIVE/INACTIVE/ARCHIVED; event
`inventory_item.created.v1` + audit. The existing `fleet_partner_inventory_items` table is the stock line
(warehouse, location, quantity), not an item master, so it was extended with `item_definition_id`
rather than duplicated; receipt lines got `item_definition_id` and `expiry_at`. Receiving: when the
SKU has a master, legacy `POST /inventory/receipts` and receipt-aggregate lines must use the master's
unit, carry a lot when lot-tracked, a serial (one unit, not already in stock) when serial-tracked and an
expiry when expiry-tracked, and the master must be ACTIVE; the stock line records the master and the
expiry. A SKU without a master is received exactly as before. GET list filters: ownerType,
ownerReference, sku, itemType, status; cursor paging.

**POST /contracts/{id}/amendments** (`contracts.manage`, `FlagContracts`, Idempotency-Key and
`expectedVersion` required). Only from an ACTIVE contract. Body: `effectiveFrom` (not before the
version in force), optional `effectiveTo`, `reason`, and any of `serviceScope`, `commercialSnapshot`,
`renewalTerms`, `terminationTerms` (omitted sections carry over). The amendment
(`fleet_partner_contract_amendments`) records the base version and proposed version number; its
content is immutable by trigger. It is raised under the same approval policy as a contract activation
(`CRM_CONTRACT_ACTIVATION`, resource `contract_amendment`): AWAITING_APPROVAL when the policy opens a
request, APPROVED otherwise. A newer amendment supersedes an open one (so a rejected proposal never
blocks the next). Event `organization.contract.amendment_created.v1`, audit, contract history row.
Activation is a second route, `POST /contracts/{id}/amendments/{amendmentId}/activate`
(`contracts.activate`, `FlagContractActivation`): it applies the existing activation rules (approval
fingerprint via `RequireApproved`, customer active and not restricted, no blocking credit hold,
mandatory documents ready), refuses an amendment whose base version is no longer in force, writes the
next immutable `fleet_partner_contract_versions` row, moves the contract row to the amended content and
version, and emits `organization.contract.activated.v1` with the amendment id. Earlier versions are
never touched; a replay returns the version already created.

**GET /provider-performance** (`performance.read`, `PERFORMANCE_SNAPSHOTS_ENABLED`). Query: `from`, `to`
(RFC 3339 or YYYY-MM-DD; default the last 30 days; at most 366 days; `to` after `from`), `branchId`
(home branch), `providerId` (membership id), `limit` (max 200), `cursor`. Lists memberships that could
ever receive company work (not INVITED/PENDING_PROVIDER_ACCEPTANCE/DECLINED/EXPIRED/CANCELLED), inside the
caller's branch scope, and computes live summaries with the existing formula v2 (classification moved to
`models.ExplainRecord` and shared with snapshot generation): marketplace and private work counted
separately (`byOrigin`), declined / expired / cancelled-before-response / cancelled-after-acceptance kept
apart, decline reasons by category, safety-related declines counted for contextual review only, the
standard explanation (no ranking, no automatic punishment, no money fields). Two queries per page
(members, then all their assignments), no N+1.

## Decisions and deviations (no ADR needed)

- Permission names follow the codes this service already uses for the same resources instead of the
  spec's generic names: `performance.read` (spec workforce.read), `inspections.manage` (spec
  maintenance.manage), `warehouse_inventory.read` / new `warehouse_inventory.manage_items` (spec
  warehouse.read/manage), `wallet.provider_allocations.create` + `.approve` (spec wallet.allocate),
  `contracts.manage` / `contracts.activate`.
- Event names follow the family each feature already emits (with `.v1`), so W7's ADR-005 rename covers
  them with the rest: `organization.provider_allocation.cancelled.v1` (spec wallet_allocation.cancelled),
  `organization.contract.amendment_created.v1`, `inspection.item_recorded.v1`,
  `inventory_item.created.v1`.
- Amendment activation is an extra route because the existing `POST /contracts/{id}/activate` answers an
  already-ACTIVE contract with its current version (idempotent replay); overloading it would let a
  replayed activation apply an amendment. `GET /inventory-items/{id}` was added alongside the list.
- `POST /inspections/{id}/items` answers 201 (the package's existing rule for `record*` operations).

## Not closed / found while working (outside W4 scope)

- Pre-existing: a contract that enters AWAITING_APPROVAL can never be activated - nothing moves it to
  APPROVED and `ActivateContract` requires APPROVED. Amendments avoid this by checking the approval with
  `RequireApproved` at activation. Worth a W2 (state machine) follow-up.
- Pre-existing: an allocation's approval request id is never persisted (it is set only on the in-memory
  result of `RequestAllocation`), so cancelling a PENDING_APPROVAL allocation cannot also cancel its
  approval request. The open approval is harmless (decide refuses a non-pending allocation) but stays
  open. Persisting the id would also start enforcing `RequireApproved` in `DecideAllocation`, which
  changes existing behaviour, so it was left for the owner of 58.x.
- `migrationlint` / `section30contract` gapless-numbering checks fail on this branch because W4's
  migrations start at the reserved `000140` while `000107`-`000139` belong to other streams; they pass
  once the ranges are merged and renumbered/filled.

## ADRs written

None.

## Changes outside fleet-partner-service

None. (`docs/openapi/section21-warehouse-fulfilment.openapi.json` at the repo root is the Fleet
warehouse contract regenerated by `services/fleet-partner-service/docs/openapi/generate_sections21_33.go`.)

## Config variables added

None (all five routes sit behind existing flags: `PROVIDER_ALLOCATION_ENABLED`, `INSPECTIONS_ENABLED`,
`WAREHOUSE_INVENTORY_ENABLED`, `CONTRACTS_ENABLED`, `CONTRACT_ACTIVATION_ENABLED`, `PERFORMANCE_SNAPSHOTS_ENABLED`).

## Migrations added

| Number | Purpose |
|---|---|
| `000127_provider_allocation_cancellation` | CANCELLED status, cancellation columns, purpose index excludes CANCELLED |
| `000128_inspection_item_records` | item records table + freeze trigger |
| `000129_inventory_item_master` | item master table, `item_definition_id` on stock and receipt lines, `expiry_at` on receipt lines, permission |
| `000130_contract_amendments` | amendments table, one-open index, immutability trigger |

All four are additive with working down files (000140's down maps CANCELLED rows to REJECTED so the old
CHECK holds).

## Test results

Environment: PostgreSQL on 127.0.0.1:55432, database `fleet_test_w4`, migrated first with
`go run ./cmd/test-migrate`. No C compiler on this host, so `-race` was not run.

- `gofmt -l`: clean for every Go file changed on this branch (checked on the committed, LF blobs).
- `go vet ./...`: clean. `go build ./...`: clean.
- `go test -p 1 -count=1 ./...` (fleet-partner-service): 97 packages ok, 3 packages failed with 4 failing
  tests:
  - `section30contract/TestMigrationReplay_LatestMigrationRollbackAndReapply` - the test pins the
    migration tip and lists per-migration markers; updated for 000140-000143 in commit
    `test(fleet): W4 migration replay markers` (2bb0d96a) and now passes. Other streams editing the same list will
    conflict at merge: keep every stream's markers, newest first.
  - `integration/TestRestrictedVisibilityRequiresElevatedPermission/RESTRICTED` - "connect test database:
    context deadline exceeded" after ~15 minutes of the integration package; passes on re-run in
    isolation (transient connection timeout, not related to W4 code).
  - `platform/migrationlint/TestLoadMigrations_RealDirectoryLoadsAndPairs` and
    `section30contract/TestInventory_NumberingAndPairingIsClean` - gapless-numbering check:
    `000140` found at position 107. Expected for reserved ranges until W2/W3 migrations land; resolved
    at merge, not in this branch.
- All W4 tests (`TestW4*`, 11 tests) pass, as do the neighbouring suites re-run after each change
  (wallet, inspections / rows 18, warehouse section 51/19-21, CRM contract, workforce rows 17,
  section 17/18/19-21/28 contract tests).
