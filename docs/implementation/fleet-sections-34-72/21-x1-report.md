# X1 report: Section 57.5 / 58 partials and Section 66 tests

Branch `fleet-close-x1`, based on staging `3c966170`. Migrations 000147-000149
(contiguous from 000147 as the closing brief asks; the coordinator renumbers
at merge). ADR-017 (new), ADR-016 (appended "Update (X1)").

## Rows closed

| Row | Commit | Main files | Tests |
|---|---|---|---|
| 58.7 asset DRAFT / PENDING_VERIFICATION | a699c015 | migration 000147; `assets/models/state.go`, `assets/usecases/verification.go`, `assets/repositories/verification.go`, `assets/repositories/safety.go`, `assets/usecases/{service,reservations,defects}.go`, `assets/http/handler.go` | `TestX1_AssetDraftVerificationLifecycle`, `TestX1_UnverifiedAssetSafetyBlock`, `TestSection58_AssetMatrixEnforcedByDatabase` (now covers the new states pair by pair) |
| 58.10 receipt DRAFT + submit route | a699c015 | `warehouse/models/inbound_outbound.go`, `warehouse/repositories/inbound_outbound.go`, `warehouse/usecases/inbound_outbound.go`, `warehouse/http/operations.go` | `TestX1_ReceiptDraftSubmit`, `TestSection58_ReceiptHistoryAndDirectReceiptAggregate` (legacy direct path unchanged) |
| 58.2 provider self-service TEMPORARILY_UNAVAILABLE | eb440b87 | `providers/http/self_availability.go`, `providers/usecases/provider_self_availability.go`, `providers/repositories/membership_lifecycle.go`, `app/wiring.go` | `TestX1_ProviderSelfTemporaryUnavailability`, `TestSection58_ProviderTemporaryUnavailability` |
| 58.5 SUBMITTED / READY_FOR_DISPATCH / IN_EXECUTION stored | c29b3ab9 | migration 000148; `orders/{models,repositories,usecases,http}` | `TestX1_OrderSpecStatusStored`, `TestSection58_OrderRequestExecution` |
| 57.5 parts reservation (`quantity_reserved`) | e3e3a7bd | migration 000149; `assets/models/part_reservations.go`, `assets/repositories/part_reservations.go`, `assets/usecases/part_reservations.go`, `maintenance/usecases/parts.go`, `maintenance/usecases/service.go`, `maintenance/http/handler.go` | `TestX1_WorkOrderPartReservationLifecycle`, `TestX1_WorkOrderCompletionReleasesParts`, `TestX1_MNT002_PartsStockConcurrency` |
| ADR-016 update, ADR-017, AsyncAPI, migration tip | 76a235f7 | `docs/adr/ADR-016-*.md`, `docs/adr/ADR-017-x1-section57-58-closure.md`, `docs/asyncapi/section61-events.asyncapi.json`, `section30contract/onboarding_migration_test.go` | `TestAsyncAPIMatchesCatalogue`, `TestMigrationReplay_LatestMigrationRollbackAndReapply` |

### What each row now does

- **58.7** `POST /assets` with `draft:true` creates a DRAFT asset. Without
  the flag the released behaviour is unchanged (AVAILABLE); the initial
  status is never taken from `operationalStatus` in the body. `POST
  /assets/{id}/submit-verification` (assets.manage, Idempotency-Key,
  expected version) needs a registration reference, an ownership type and a
  current asset document -> PENDING_VERIFICATION
  (`asset.pending_verification.v1`). `POST /assets/{id}/verify`
  (compliance.manage) -> AVAILABLE (`asset.available.v1`), refused for the
  submitter, with an expired/revoked/rejected document or an uncovered
  safety block. `POST /assets/{id}/reject-verification` (compliance.manage,
  reason) -> DRAFT (`asset.verification_rejected.v1`). Every step writes
  asset history and audit. The trigger matrix (000147) allows only
  DRAFT -> PENDING_VERIFICATION -> AVAILABLE | DRAFT. Unverified assets are
  refused by reservation and hard-blocked by eligibility; safety blocks on
  them are recorded without moving them into BLOCKED. Remediable issue goes
  to DRAFT instead of the spec's "restricted" (ADR-017 decision 1).
- **58.10** `draft:true` on `POST /warehouse-receipts` creates a DRAFT
  receipt (`warehouse_receipt.created.v1`, history row ''->DRAFT). `POST
  /warehouse-receipts/{id}/submit` (warehouse_receipts.manage,
  Idempotency-Key, expected version) moves DRAFT -> EXPECTED with history
  (command SUBMIT), audit and `warehouse_receipt.expected.v1`. A DRAFT
  cannot arrive; a draft can be cancelled. `POST /inventory/receipts`
  (legacy direct stock) is untouched.
- **58.2** `POST /internal/fleet-partner/v1/providers/{providerId}/unavailable`
  (reason, optional until) and `/available`, mounted with the provider
  self-service routes (SelfResolver: caller allowlist
  `PROVIDER_MEMBERSHIP_ALLOWED_CALLERS` + owning provider service; the
  membership is resolved from the verified caller and :providerId). They
  call the existing `SetTemporarilyUnavailable` /
  `ClearTemporaryUnavailability` (one transition path: matrix, membership
  history, audit, outbox). Actor: `platform_service` / `provider:<id>`. A
  provider may not clear an unavailability their company set.
- **58.5** `spec_status` is a STORED generated column over `status`
  (000148): backfilled by the migration, impossible to drift, same mapping
  as the released `specStatus` (proved for every stored status). Reads
  return the stored value; `GET /orders?specStatus=` filters on it
  (queryallow updated). Chosen over an ADR proving derivation suffices
  because it makes the states queryable/indexable while keeping output
  identical.
- **57.5** `POST /maintenance/work-orders/{id}/parts` reserves free stock
  (on hand - reserved) at a location for an APPROVED / SCHEDULED /
  IN_PROGRESS / WAITING_PARTS work order; `.../parts/{reservationId}/issue`
  (IN_PROGRESS / WAITING_PARTS / QUALITY_CHECK) moves reserved to consumed:
  balance on hand and reserved fall together, part projection falls, an
  ISSUE stock movement against the work order is written;
  `.../parts/{reservationId}/release` unreserves; completing or cancelling
  the work order releases everything outstanding in the same transaction;
  `GET .../parts` lists. One guarded row UPDATE per balance change, lock
  order work order -> reservation -> part -> balance; insufficient free
  stock answers `409 inventory_insufficient`. The existing balance CHECK
  (reserved <= on hand) now also stops `POST /stock-movements` ISSUE from
  taking reserved units. Invariant (proved in tests): balance reserved =
  sum of outstanding live reservations. Events
  `work_order.part_reserved/issued/released.v1` plus
  `stock_movement.recorded.v1` and `part.reorder_required.v1` on issue.

## Section 66 tests (coordinator addition)

| ID | Test | Behaviour |
|---|---|---|
| WH-001 | `TestX1_WH001_ReceiptShortageAndDamage` | Shortage and damage put the receipt in EXCEPTION with open line discrepancies; stock booked only for the accepted quantity, damaged held QUARANTINED; put-away refused while open. Existing behaviour, new focused test. |
| WH-002 | `TestX1_WH002_PutawayClaimConcurrency` | The completed receipt creates exactly one put-away task (a second complete is refused); two workers claim it concurrently -> exactly one lease, owner matches the winner. Existing behaviour, new concurrency test. |
| WH-003 | `TestX1_WH003_PickReservationConcurrency` | 5 concurrent releases of 3 units against 10 on hand -> exactly 3 admitted, reserved 9, never over-reserved. Existing behaviour, new test. |
| MNT-002 | `TestX1_MNT002_PartsStockConcurrency` | Two work orders reserve the final unit concurrently -> one success, one `inventory_insufficient`; two concurrent free-stock ISSUE movements of the final unit -> exactly one; stock never negative. New behaviour (reservation flow). |
| ASSET-001 | `TestX1_ASSET001_AssetReservationRace` | Six concurrent reservations of the same asset window -> exactly one; one live reservation row. |

Each test carries `// Section 66: <ID>` directly above it and the ID in its name.

## Not closed

None of the five listed rows. Not built (no consumer in Fleet): a backorder
record for refused part reservations (the 409 is the signal); events for
the spec's `transport_order.ready_for_dispatch` / `in_execution` (the
stored state is new, the existing order events are unchanged).

## Unified / reused rather than duplicated

- Inventory location code normalization now has one rule
  (`assets/models.InventoryLocationCode`); the repository helper delegates to it.
- Provider self-unavailability reuses the company transition; no second path.
- Receipt submit reuses `ReceiptCommand` / `TransitionReceipt` (matrix edge
  DRAFT -> EXPECTED was already present from W2).
- Asset verification reuses asset history, the status-guard trigger,
  safety-block coverage (`UncoveredSafetyBlocks`) and document expiry checks.

## ADRs

- ADR-017 (X1): decisions for all five closures (draft opt-in, reject ->
  DRAFT, unverified safety blocks, provider may only clear own
  unavailability, generated `spec_status`, reservation locking).
- ADR-016: appended "Update (X1)" table.

## Changes outside fleet-partner-service

None.

## Config variables added

None.

## Migrations added

- 000147_asset_verification_states (CHECK widening, guard function, 5 nullable columns, partial index; down folds unverified assets to OUT_OF_SERVICE)
- 000148_order_spec_status (generated column + index)
- 000149_work_order_part_reservations (table; down resets quantity_reserved to 0)

## Shared files touched (merge attention)

`internal/events/section61_catalogue.go` (new block at the top),
`docs/asyncapi/section61-events.asyncapi.json` (regenerated),
`internal/platform/riskregistry/registry.go`,
`internal/platform/objectauth/registry.go`,
`internal/platform/queryallow/registry.go` (`/orders` gains `specStatus`),
`internal/section28contract/route_coverage_test.go`,
`internal/section18contract/openapi_test.go` (route count 67 -> 74),
`docs/openapi/section18-assets-maintenance.openapi.json` (7 operations),
`internal/section30contract/onboarding_migration_test.go` (tip 000149, three markers),
`internal/app/wiring.go` (`InternalProviderSelfServiceRoutes`),
`/docs/openapi/section21-warehouse-fulfilment.openapi.json` (repo root, regenerated: submit route),
`internal/platform/queryallow/registry.go` also gains `/maintenance/work-orders/:workOrderId/parts`.

## Test results

Against real PostgreSQL (`fleet_test_x1` on 127.0.0.1:55432), after `go run ./cmd/test-migrate`:

- `go build ./...` and `go vet ./...`: clean.
- `gofmt -l` over every file touched: clean (files rewritten with LF; git normalizes).
- `go test -p 1 -count=1 ./...` (final run, commit 67e1c8c5): **EXIT=0, 107 packages ok, 0 failing**
  (185 packages have no test files).
- The first full run (before 67e1c8c5) had two real catalogue misses, fixed in 67e1c8c5
  (`TestTenantListRoutesRejectUnknownQueryAndBadPaging`: parts list not in queryallow;
  `TestSection21BidirectionalRouteParity`: submit route missing from the Section 21 OpenAPI), and two
  timing failures that passed on re-run in isolation and in the final full run
  (`TestSection24AnalyticsRecommendationsAutomationAndGovernance` job drain,
  `TestDeparturePolicyBlocksUnacknowledgedExecutionStart` "connect test database: context deadline exceeded").
- Migration replay (000147-000149 up, down, up) passes in `TestMigrationReplay_LatestMigrationRollbackAndReapply`.
- `-race` not run: no C compiler on this host.
- Other modules: none touched.
