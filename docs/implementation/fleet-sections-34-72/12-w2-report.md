# W2 report: Section 58 state machines and lifecycle routes

Branch `fleet-s34-w2`, based on `cac3d38b`. Migrations 000107-000115.

Pattern used everywhere: the transition matrix lives in the feature's
`models` (pure, unit-tested against every pair), the use case checks it under
a row lock with the expected version, and the repository write carries a
from-status guard (`AND status = <from>` or `AND status = ANY(<predecessors>)`)
so a status write that skips the matrix is refused. Every move writes history
(where the aggregate has a history table), audit and an outbox event in the
same transaction. Event names go through the existing `Publish` API; the
envelope was not touched.

## Rows closed

| Row | Commit | Main files | Tests |
|---|---|---|---|
| 58.1 Organization | d4e94a95 | `organizations/models/lifecycle.go`, `usecases/closure.go`, `repositories/closure_obligations.go`, `repositories/organizations.go`, migration 000107 | `TestOrganizationTransitionMatrix`, `TestSection58_OrganizationRepositoryRefusesIllegalTransition`, `TestSection58_ClosureRefusedOutsideOperatingStates`, `TestSection58_ClosureCheckersReadFleetData`, `TestOrganizationClosure_*` |
| 58.7 Asset (+ `POST /assets/{id}/reserve`) | 96cdd03d | `assets/models/state.go`, `usecases/reservations.go`, `repositories/reservations.go`, `repositories/safety.go`, `platform/approvalgate`, `app/approvalgate_adapter.go`, migration 000108 | `TestSection58_AssetMatrixEnforcedByDatabase`, `TestSection58_RetiredAssetIsNeverBlocked`, `TestSection58_AssetRetirementRequiresRealApproval`, `TestSection58_AssetReservation`, `TestSection58_AssetReserveRoute` |
| 58.9 Invoice | b89cc3a7 | `financeops/models/rules.go`, `usecases/invoices.go`, `repositories/repository.go`, `http/analysis.go`, migration 000109 | `TestInvoiceTransitionMatrix`, `TestSection58_InvoiceLifecycle` |
| 58.8 Work order | 3585b0b1 | `maintenance/models/models.go`, `usecases/service.go`, `repositories/repository.go`, config, migration 000110 | `TestWorkOrderTransitionMatrix`, `TestSection58_WorkOrderLifecycle` |
| App B inspection result | 882139eb | `inspections/models/models.go`, `repositories/repository.go`, migration 000111 | `TestNormalizeResultAcceptsLegacyValues`, `TestSection17And18EndToEnd` |
| 58.3 Offer | dd4fdcf9 | `marketplace/models/offer_state.go`, `usecases/offer_lifecycle.go`, `offer_response.go`, `event_ingestion.go`, `request_lifecycle.go`, `opportunity.go`, `execution_start_worker.go` | `TestOfferTransitionMatrix`, `TestSection58_DelegatedAcceptanceReservesUntilSourceConfirms`, `TestSection58_RefusedReservationReleasesTheOffer`, `TestSection58_UnconfirmedReservationExpires` |
| 58.2 Membership (+ `POST /providers/{id}/activate`) | 868734b4 | `providers/models/models.go`, `usecases/membership_lifecycle.go`, `usecases/lifecycle.go`, `usecases/administration.go`, `repositories/membership_lifecycle.go`, `organizations/http/provider_admin_handlers.go`, `app/reconciliation_workers.go`, migration 000112 | `TestSection58_ProviderActivationGatesAndRoute`, `TestSection58_ProviderTemporaryUnavailability`, `TestSection58_MembershipWorkerExpiresAndRemoves` |
| 58.5 Order (+ `POST /orders/{id}/request-execution`) | 05cc489e | `orders/models/models.go`, `usecases/request_execution.go`, `repositories/repository.go`, `http/manifest.go`, `privateoperations/models/projection.go`, migration 000113 | `TestOrderExecutionRequestedEdges`, `TestSection58_OrderRequestExecution` |
| 58.6 Shipment | bb84ad43 | `shipments/models/models.go`, `repositories/repository.go`, `privateoperations/models/projection.go`, `app/private_execution_events.go`, `app/manifests_wiring.go`, `manifests/usecases/service.go`, migration 000114 | `TestShipmentMilestoneMatrix`, `TestShipmentMilestoneMapping`, `TestSection58_ShipmentDeliveryMilestones`, `TestSection58_DeliveredRequiresRequiredProof`, `TestSection58_ManifestCloseMarksShipmentManifested` |
| 58.10 Receipt | be381d42 | `warehouse/models/inbound_outbound.go`, `repositories/inbound_outbound.go`, `usecases/inbound_outbound.go`, `usecases/service.go`, `http/operations.go`, migration 000115 | `TestSection58_ReceiptHistoryAndDirectReceiptAggregate`, `TestSection51WarehouseJourney` |
| 58 preamble | across the commits above | offer SetStatus guard, `cancelOpenWork` audit+outbox, asset and work-order raw status SQL replaced | as above |
| Coordinator defect: CRM contract stuck in AWAITING_APPROVAL | 0483ba99 | `crm/usecases/contract_approval.go`, `contracts.go`, `workers.go`, `repositories/contracts.go` | `TestSection58_ContractApprovalDecisionMovesTheContract`, `TestCRM*` |

### What each row now does

- **58.1** REJECTED, RESTRICTED, CLOSURE_PENDING added. The matrix moved to
  `models` and `UpdateStatus` re-checks it with a from-status guard.
  Verification rejection now gives REJECTED (resubmission allowed);
  remediable findings still give CHANGES_REQUIRED. A closure request moves the
  company to CLOSURE_PENDING (only from ACTIVE/RESTRICTED/SUSPENDED); rejection
  restores the earlier state; execution goes through `RequireTransition`
  (legacy open requests pass through CLOSURE_PENDING first). The always-UNKNOWN
  checkers are replaced by checkers that count open offers, assignments
  (marketplace and private), unfinished trips, pending wallet allocations and
  posting operations, withdrawals, open payroll periods, active legal holds,
  open exports, open claims and open incidents in Fleet's own tables; a query
  failure reads as UNKNOWN. Closure can now complete when everything is clear.
- **58.7** RESERVED and INSPECTION_DUE added; a database trigger enforces the
  operational and lifecycle matrix on every write (proven by trying every
  pair as a raw UPDATE). Fixed the bug: the decline block compared
  RETIRED/ARCHIVED with `operational_status`; it now uses `lifecycle_status`,
  and the trigger refuses any operational change on a retired asset.
  Retirement needs an `ASSET_RETIREMENT` approval (platform-default policy seeded, owner/admin, no
  self-approval) through the existing approvals service, behind a new
  feature-neutral `approvalgate.Port`. `POST /assets/{id}/reserve`
  (assets.assign; from, to, purpose; at most 30 days; refuses overlap with
  live reservations and planned/active assignments; blocked/maintenance
  assets refused). The Section 18 sweep starts scheduled reservations,
  expires ended ones, and moves AVAILABLE assets with overdue maintenance to
  INSPECTION_DUE and back. Assignment of a RESERVED asset consumes the
  reservation. Events: `asset.reserved.v1`, `asset.reservation_expired.v1`,
  `asset.inspection_due.v1`, `asset.available.v1`.
- **58.9** Approve only from PENDING_APPROVAL; the person who created or
  submitted the invoice can neither approve nor reject it. New REJECTED with
  resubmission (`POST /invoices/{id}/reject`, invoices.approve, reason
  required). Cancelling an ISSUED or OVERDUE invoice is a void: without an
  approval it raises an `INVOICE_VOID` approval request and returns it; with
  the approved request it issues a reversal credit note for the outstanding
  amount, reverses the receivable and sets VOIDED. A part-paid invoice cannot
  be voided. The overdue sweep now also sets OVERDUE on ISSUED/PARTIALLY_PAID
  invoices and emits `invoice.overdue.v1`. Append-only
  `fleet_partner_invoice_status_history` written by every status change
  (including payment-driven ones); `GET /invoices/{id}/status-history`.
- **58.8** SCHEDULED, WAITING_PARTS, QUALITY_CHECK, RETURNED_TO_SERVICE with a
  pinned matrix; approve only from PENDING_APPROVAL; the requester and the
  submitter can never approve; work orders estimated at or above
  `FLEET_PARTNER_WORK_ORDER_APPROVAL_THRESHOLD_MINOR` also need an approved
  `WORK_ORDER_APPROVAL` request (raised on the first approve call). Return to
  service moves the work order to RETURNED_TO_SERVICE with history.
- **App B** FAIL_NONCRITICAL / FAIL_CRITICAL written; legacy values valid and
  normalized on read; safety queries accept both.
- **58.3** Offer `SetStatus` requires one of the target's predecessors.
  Delegated provider acceptance holds the offer RESERVED
  (`organization_offer.reserved.v1`); the source's reservation event for this
  organization, a created trip, or a confirmed execution start move it to
  ACCEPTED (`organization.offer.accepted.v1`); a released reservation moves it
  back to OFFERED, reopens providers who lost the race and cancels the refused
  acceptance's not-yet-executing assignment (`organization_offer.released.v1`).
  Source request expiry leaves open offers EXPIRED (not CANCELLED).
  `cancelOpenWork` now writes audit and outbox. RESERVED offers expire 15
  minutes after their deadline if the source never confirms, cancelling the
  assignment.
- **58.2** TEMPORARILY_UNAVAILABLE (reason, optional end time; stays a live
  membership) via `POST /providers/{id}/unavailable` and `/available`
  (providers.manage, If-Match). Activation gates gained
  `service_role_assigned` (supported service category and, when capabilities
  are recorded, one in force) and `compliance_clear` (no applied restriction,
  no non-compliant/expired/restricted compliance status for the membership or
  provider). `POST /providers/{id}/activate` (providers.manage) runs the same
  gated activation, names failing gates, and is idempotent (ACTIVE answers 200
  with no change, one activation event). A worker running with the provider
  reconciler expires memberships whose invitation deadline passed, returns
  ended unavailability to ACTIVE, and completes ENDING -> REMOVED once no live
  work remains; removing a provider who still holds work now moves them to
  ENDING instead of refusing.
- **58.5** EXECUTION_REQUESTED added. `POST /orders/{id}/request-execution`
  (orders.manage, Idempotency-Key, If-Match) moves an ASSIGNED order to
  EXECUTION_REQUESTED and reports the execution operations. The execution
  request itself is the single idempotency-keyed private execution created
  when the provider accepted (sent by the private execution worker through
  the private execution adapter); the command never creates or re-sends one,
  and an OUTCOME_UNKNOWN operation stays with the read-back reconciliation.
  Replays answer with the current state. Order `SetStatus` requires a
  predecessor (plus the projection-only cancellation edges). Orders expose
  `specStatus` (SUBMITTED / READY_FOR_DISPATCH / IN_EXECUTION mapping, ADR-007).
- **58.6** MANIFESTED, PICKED_UP, AT_HUB, OUT_FOR_DELIVERY, DELIVERED,
  DELIVERY_FAILED, RETURNING, RETURNED, EXCEPTION with the spec matrix.
  Authoritative execution events project the milestones; DELIVERED requires
  the published BLOCK proof policy to be satisfied by captured,
  non-rejected proof records, otherwise the shipment goes to EXCEPTION.
  Manifest close marks carried shipments MANIFESTED. Order aggregation counts
  DELIVERED as completed and RETURNED as failed. Shipment `SetStatus`
  requires a predecessor.
- **58.10** Append-only receipt status history written on create and every
  move (`GET /warehouse-receipts/{id}/status-history`); `TransitionReceipt`
  checks the matrix and the from-status. `POST /inventory/receipts` now
  records a one-line receipt aggregate walked EXPECTED -> ARRIVED -> RECEIVED
  -> COMPLETED in the same transaction as the stock movement.
- **CRM contracts (coordinator)** the approval decision moves AWAITING_APPROVAL
  to APPROVED (approved) or back to DRAFT (rejected/expired/invalidated), with
  history, audit citing the approval and an outbox event
  (`organization.contract.approved.v1` / `organization.contract.approval_denied.v1`).
  Activation applies a pending decision first, so one call goes
  AWAITING_APPROVAL -> APPROVED -> ACTIVE; the CRM contract worker resolves
  decisions in the background. Written against `cac3d38b`; W4's amendment
  routes (migration 000143) were not in this branch, so the merge should be
  checked: the change touches only `ActivateContract`'s pre-activation block,
  a new file, the worker pass and one new repository query.

## Rows not fully closed

- **58.7 asset `draft` / `pending_verification`** not added (no command
  creates an unverified asset; needs an onboarding decision). ADR-007.
- **58.10 DRAFT on create**: needs a submit/expect route (Section 59, W4); the
  matrix edge DRAFT -> EXPECTED | CANCELLED is in place. ADR-007.
- **58.2 provider-side TEMPORARILY_UNAVAILABLE**: the use case accepts any
  actor, but only the company routes are mounted; the provider path through
  the execution services' internal API is not wired.
- **58.5 stored REJECTED/SUBMITTED/READY_FOR_DISPATCH/IN_EXECUTION** are
  mapped (`specStatus`), not stored. ADR-007.

## ADRs

- `services/fleet-partner-service/docs/adr/ADR-007-w2-section58-state-vocabulary.md`
  (W2). Number may collide with other streams' ADRs at merge; renumber then.

## Changes outside fleet-partner-service

- Repository-level `docs/openapi/section21-warehouse-fulfilment.openapi.json`
  and `section22-finance-billing-payroll.openapi.json`: regenerated with the
  existing generators for the three new routes (additions only).
- No changes to other services or `shared/go`.

## Config variables added

- `FLEET_PARTNER_WORK_ORDER_APPROVAL_THRESHOLD_MINOR` (default 50000000, NGN
  500,000; negative refused by `Validate`). In `Config` W2 block and
  `.env.example`.

## Migrations added

000107 organization states, 000108 asset states + reservations + asset status
trigger + ASSET_RETIREMENT policy, 000109 invoice states + status history +
INVOICE_VOID policy, 000110 work-order states + cost/requester columns +
WORK_ORDER_APPROVAL policy, 000111 inspection results, 000112 membership
TEMPORARILY_UNAVAILABLE, 000113 order EXECUTION_REQUESTED, 000114 shipment
milestones, 000115 receipt status history. All reversible; the replay test
(`TestMigrationReplay_LatestMigrationRollbackAndReapply`) now covers each.
000108-000110 carry SECTION30-CLEANUP-RELEASE metadata (they update the
policy row they insert).

## Other routes added (registries updated)

`POST /assets/{id}/reserve`, `POST /providers/{id}/activate`,
`POST /providers/{id}/unavailable`, `POST /providers/{id}/available`,
`POST /orders/{id}/request-execution`, `POST /invoices/{id}/reject`,
`GET /invoices/{id}/status-history`,
`GET /warehouse-receipts/{id}/status-history` — in `riskregistry`,
`objectauth` / route-coverage where those enumerate the feature, and the
feature's OpenAPI file.

## Test results

Run against PostgreSQL on 127.0.0.1:55432, database `fleet_test_w2`, after
`go run ./cmd/test-migrate`:

- `gofmt`: clean for every file touched (checked with CRLF stripped; the
  checkout uses `core.autocrlf=true`, so plain `gofmt -l` flags every file in
  the module, touched or not).
- `go vet ./...`: clean.
- `go build ./...`: clean.
- `go test -p 1 -count=1 ./...`: **exit 0, 102 packages ok, 0 failures**
  (final run after commit `bafcd454`). The first full run found 5 failures,
  all fixed in `bafcd454`: two new routes missing from the query allowlist,
  a legacy test making an organization move the new matrix forbids, and three
  W2 test-fixture mistakes; while fixing them a real defect surfaced and was
  fixed (a contract approval denial found at activation was rolled back with
  the refused activation).
- A failure seen in some filtered runs during development
  (`TestPrivateProviderDeclineCreatesNoExecutionAndReassignmentRequiresNewDecision`,
  message not present in the source) did not reproduce on the base commit or
  in either full run.
- `TestMigrationReplay_LatestMigrationRollbackAndReapply` (DB-backed) passes:
  000107-000115 apply, roll back and re-apply.
- `-race`: not run; no C compiler on this host (cgo unavailable).
