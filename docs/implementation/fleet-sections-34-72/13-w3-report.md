# W3 report: Section 57 schema catalogue and provider branches

Branch `fleet-s34-w3`, base `cac3d38b`. Migrations `000120`-`000130` (inside the
W3 range `000120`-`000139`). Every new table is written by a real flow and
covered by a PostgreSQL integration test.

## Rows closed

| Gap | Commit | Main files | Test |
|---|---|---|---|
| 57.2 provider_branch_assignments + `POST /providers/{id}/branches` | `003aa87e` | `migrations/000120_*`, `providers/usecases/branch_assignments.go`, `providers/repositories/branch_assignments.go`, `organizations/http/provider_admin_handlers.go` | `TestW3ProviderBranchAssignments` |
| 57.2 provider_decline_events + `GET /providers/{id}/declines` | `003aa87e` | `migrations/000121_*`, `platform/declinelog`, marketplace `assignment_service.go` / `offer_response.go`, `privateoperations/usecases/service.go`, `providers/usecases/administration.go` | `TestAcknowledgementLeavesSafetyDeclineIntact`, `TestOfferDeclineFreesOnlyThatProvider` (offer), private decline in `private_execution_worker_test.go` (all via `assertDeclineEvent`) |
| 57.2 provider_availability_projections | `1fa5ac25` | ADR-007 (on-read derivation kept) | n/a (ADR) |
| 57.5 route_assignments | `9528fc13` | `migrations/000122_*`, `routes/usecases/route_assignments.go`, `routes/repositories/route_assignments.go`, privateoperations `StopDecisionSink`, `app/section16_wiring.go` | `TestW3RouteAssignmentsFollowPublicationAndStopDecisions` |
| 57.5 work_order_tasks | `1b69d7d4` | `migrations/000123_*`, `maintenance/usecases/tasks.go`, `maintenance/repositories/tasks.go`, routes + OpenAPI section 18 | `TestW3WorkOrderTasksGateCompletion` |
| 57.5 inventory_locations / inventory_balances | `d39220b7`, `0cf1ba7f` (decrement fix) | `migrations/000124_*`, `assets/repositories/inventory_balances.go`, `assets/usecases/operations.go` | `TestW3InventoryBalancesFollowStockMovements` |
| 57.6 inventory_lots | `d39220b7` | `migrations/000124_*`, `warehouse/usecases/inbound_outbound.go` | `TestSection51WarehouseJourney` (extended) |
| 57.6 receivable_ledger_entries | `a764b0e0` | `migrations/000125_*`, financeops `repository.go`, `invoices.go`, new routes `GET /receivables/{id}/ledger`, `POST /receivables/{id}/write-off` | `TestW3ReceivableLedger` |
| 57.6 payroll_entries | `60f94120` | `migrations/000126_*`, `financeops/repositories/payroll_entries.go`, `usecases/payroll.go` | `TestSection22FinancePayrollAndAuthorityBoundaries` (extended) |
| 57.6 provider_statements | `60f94120` | `migrations/000127_*`, `payroll.go` `providerMonthlyStatements` | `TestSection22FinancePayrollAndAuthorityBoundaries` (extended) |
| 57.6 budget_lines | `0cf1ba7f` | `migrations/000128_*`, financeops `expenses.go` (repo + usecase) | `TestW3BudgetLinesAndCostAllocationSources` |
| 57.6 cost_allocations sources | `0cf1ba7f` | `migrations/000128_*`, financeops `analysis.go` (repo + usecase) | `TestW3BudgetLinesAndCostAllocationSources` |
| 57.7 wallet projections | `7c722061` | `migrations/000129_*`, `companywallet/repositories/balance_projections.go`, `usecases/workers.go`, `usecases/service.go`, `platformclients/payment_wallet.go` | `TestRow13_9a_ProjectionRefreshWorker` (extended) |
| 57.7 dead_letter_messages | `54b218dd` | `migrations/000130_*` (triggers), `platform/deadletters`, `backgroundops/http/internal.go`, `cmd/worker_operations_routes.go` | `TestW3DeadLetterRegister` |
| 57.8 runtime role / 71.2.3 | `57cb7950` | `scripts/db/runtime-role.sql`, `docs/configuration.md` | `TestW3RuntimeRoleIsLeastPrivilege` |

## What each table does

- **provider_branch_assignments**: one active primary per membership (partial
  unique index), any number of secondaries, history kept by `ends_at`.
  Written by provider creation (home branch), `PATCH /providers/{id}` (home
  branch change moves the primary) and `POST /providers/{id}/branches`
  (`providers.manage`, `Idempotency-Key` required via the shared store, and a
  repeated placement is a no-op). `home_branch_id` is kept equal to the active
  primary. Event `provider_branch.changed.v1` (the `.v1` suffix every current
  event carries until the ADR-005 rename). Backfilled from `home_branch_id`.
- **provider_decline_events**: append-only (trigger + runtime-role grants),
  `UNIQUE(source_type, source_id)`, written in the same transaction by the
  marketplace assignment decline, the provider offer decline and the private
  assignment decline. Safety classification is the path's own flag OR a
  reason-code check. Free text is stored but never returned. Backfilled from
  the three older tables. Organization-level offer declines (no provider) are
  not provider declines and are not logged here.
- **route_assignments**: written when a route plan is published (earliest stop
  deadline, asset resolved from the vehicle reference). Stop decisions and
  stop expiry move it in the deciding transaction (ACCEPTED only when every
  stop is accepted; DECLINED/EXPIRED on the first such stop); route cancel sets
  CANCELLED. Events `route_assignment.created.v1` / `.status_changed.v1`.
- **work_order_tasks**: `GET/POST /maintenance/work-orders/{id}/tasks`,
  `POST .../tasks/{taskId}/complete` (DONE or SKIPPED with a note). Completion
  of a work order with any PENDING task fails with `work_order_tasks_incomplete`.
- **inventory_locations / inventory_balances**: every stock movement upserts
  its location (by the movement's location code, per branch) and changes the
  balance in the same transaction; a location can never go negative even when
  the part total could. Backfilled from existing movements.
  `quantity_reserved` stays 0 (parts have no reservation flow yet).
- **inventory_lots**: lot-tracked warehouse receipt lines record one lot row
  per stock line they feed (available and quarantined), with optional
  `manufactureDate` / `expiryDate` on the receive command.
- **receivable_ledger_entries**: append-only subledger (INVOICE_ISSUED,
  PAYMENT_RECEIVED, CREDIT_NOTE, WRITE_OFF) with `balance_after_minor`; history
  replayed for existing receivables. New write-off command (uses the
  previously unused `receivables.reconcile` permission, HIGH_RISK).
- **payroll_entries**: rebuilt per provider on payroll calculation; status
  follows approve/post/reverse; posting links `allocation_command_id` (the
  posting operation that paid it). Returned as `entries` on the payroll period.
- **provider_statements**: monthly, stored; opening = previous closing per
  currency; sources are completed company allocations, confirmed payroll
  postings, deductions/reversals and completed withdrawals. Closed months are
  written once and never rewritten; the open month is refreshed. Returned as
  `statements` (additive) on `GET /providers/{id}/statements`.
- **budget_lines**: lines by branch, cost centre and category; `cost_centre_id`
  set when the code names a configured cost centre (existing budgets
  migrated); lines must sum to the approved amount; the budget projection job
  maintains line committed/actual.
- **cost_allocations**: `FUEL`, `WORK_ORDER` (total = asset cost entries of the
  source) and `PAYROLL` (total = net of the period's payroll entries) besides
  `EXPENSE`, each validated against the source total and eligibility.
- **organization_wallet_projections / provider_subwallet_projections**: one
  balance row each, written by the wallet projection refresh (which now also
  refreshes stale provider sub-wallets) and by the authoritative wallet read;
  NULL balance = authority reported none. `GET /wallet` shows the stored
  balance.
- **dead_letter_messages**: filled by triggers on `fleet_partner_jobs`,
  `fleet_partner_outbox`, `fleet_partner_inbox` (`FAILED`) and
  `fleet_partner_webhook_deliveries`, so every path that dead-letters is
  covered; identifiers only, never payloads; a replay resolves the entry
  automatically. Internal operator routes `GET /operations/dead-letters` and
  `POST /operations/dead-letters/{id}/resolve` (caller allowlist, audited with
  the caller as actor; platform-scoped rows audit under `PLATFORM`).
- **runtime role**: `scripts/db/runtime-role.sql`, idempotent; DML only, no
  CREATE, no TRUNCATE, no UPDATE/DELETE on any trigger-guarded append-only
  table (discovered from the catalog). Deploy usage in `docs/configuration.md`.

## Rows not closed

- **57.2 provider_availability_projections**: not built. No service produces
  `provider.availability.changed` and no ingest exists (60-1/60-2, W7/W8), so
  the table would never be written. ADR-007 keeps the on-read derivation and
  records how the table is added once a producer exists.
- Dead-letter register covers jobs, outbox, inbox and webhook deliveries (the
  four named in the brief). Feature-specific dead-letter states (CRM
  notifications, finance operations, allocations/withdrawals, exports,
  imports, document cases, synchronization) are not mirrored into it.
- `inventory_balances.quantity_reserved` is never above 0: parts have no
  reservation flow to maintain it.

## ADRs written

- `services/fleet-partner-service/docs/adr/ADR-015-w3-provider-availability-on-read.md`
  ("ADR-007 (W3)"). Number may collide with another stream's next ADR; renumber
  at merge if needed.

## Changes outside fleet-partner-service

- `services/payment-wallet-service/internal/features/finance/http/handler.go`:
  `GET /wallets/:id` now also returns `availableMinor` and
  `pendingSettlementMinor`; `GET /earning-accounts/:id` returns `payableMinor`
  and `heldMinor`. Why: the 57.7 balance projections need the balances the
  wallet already holds. Compatibility: additive JSON fields on existing
  permission-checked reads; nothing removed. `go vet` and `go test ./...` pass.
- `docs/openapi/section22-finance-billing-payroll.openapi.json` (repo root):
  the two new receivables routes.

## Shared files touched that other streams may also touch

- `internal/platform/migrationlint/migrationlint.go`: numbering check now
  allows gaps (reserved ranges leave them) but still refuses duplicates and
  non-increasing numbers. Every stream except W2 needs this.
- `internal/section30contract/onboarding_migration_test.go`: tip and markers
  for 000120-000130 (other streams will add theirs; merge by keeping all
  markers in descending order and the highest tip).
- `internal/integration/section22_23_test.go` and
  `internal/architecture_auth_test.go`: the "no Fleet ledger" guards now allow
  exactly `fleet_partner_receivable_ledger_entries` (spec 57.6 requires it; it
  is an accounts-receivable subledger of invoice balances, not money).
- `riskregistry`, `objectauth` registry, `section28contract` route coverage,
  `docs/section28-sensitive-column-inventory.json` (regenerated),
  `section18` OpenAPI + route count (62 -> 65).

## Config variables added

None. No spec 67.9 flag covers these rows; the new behaviour sits behind the
existing feature gates of each area (MAINTENANCE_ENABLED, RECEIVABLES_ENABLED,
PAYROLL_ENABLED, budgets/expenses, wallet projection refresh).

## Migrations added

000120 provider_branch_assignments, 000121 provider_decline_events,
000122 route_assignments, 000123 work_order_tasks, 000124 inventory locations,
balances and lots, 000125 receivable_ledger_entries, 000126 payroll_entries,
000127 provider_statements, 000128 budget lines and cost allocation sources,
000129 wallet balance projections, 000130 dead_letter_messages. All paired,
additive, backfill by INSERT ... SELECT; rollback/reapply exercised by
`TestMigrationReplay_LatestMigrationRollbackAndReapply`.

## Test results

Against `postgres://postgres@127.0.0.1:55432/fleet_test_w3` (migrated with
`go run ./cmd/test-migrate` first):

- `go build ./...` and `go vet ./...`: clean.
- `gofmt`: clean for every Go file touched (checked with CR stripped; the
  Windows checkout uses CRLF, which makes plain `gofmt -l` list every file).
- `go test -p 1 -count=1 ./...` for fleet-partner-service: **exit 0, 100
  packages ok, 0 failing** (186 packages without tests), including the full
  PostgreSQL integration package.
- An earlier full run on this branch surfaced six failures, all caused by W3
  and fixed in `ea0c4d64` / `ea435833`: two "no Fleet ledger" schema guards and
  one source-text guard (now allowing exactly the spec 57.6 subledger and the
  57.7 projections), the query allowlist for the two new collection reads, the
  Section 27 OpenAPI parity for the dead-letter routes, and one wrong test
  expectation (a fatigue decline is safety related).
- payment-wallet-service: `go vet ./...` and `go test ./...` pass.
- `-race` not run: no C compiler on this host.

## Commits

`003aa87e`, `9528fc13`, `1b69d7d4`, `d39220b7`, `a764b0e0`, `60f94120`,
`0cf1ba7f`, `7c722061`, `54b218dd`, `57cb7950`, `1fa5ac25`, `ea0c4d64`,
`ea435833`, plus this report.
