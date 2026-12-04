# ADR-016 (W2): Section 58 state vocabularies kept with a documented mapping

- Status: PROPOSED (work stream W2, 2026-12-04)
- Affected specification: Sections 58.5, 58.7, 58.10, Appendix B

## Context

Section 58 names one state vocabulary per aggregate. Several Fleet
aggregates already had released vocabularies, stored in rows, events,
API responses and other features' SQL (eligibility checks, analytics,
projections). Renaming them would be a breaking, data-rewriting change with
no behavioural gain. W2 enforced every Section 58 transition matrix (Go
matrix plus a from-status guard in the repository, and for assets a database
trigger), added the states that carry new behaviour, and mapped the rest.

## Decision

1. **Assets (58.7)** keep two columns: `operational_status` and
   `lifecycle_status`. Added `RESERVED` and `INSPECTION_DUE`. Mapping
   (exposed as the derived `state` field on every asset):
   `available`=AVAILABLE, `reserved`=RESERVED, `assigned`=ASSIGNED,
   `in_operation`=IN_USE, `inspection_due`=INSPECTION_DUE,
   `maintenance_hold`=UNDER_MAINTENANCE or OUT_OF_SERVICE,
   `restricted`=BLOCKED (safety block), `retired`=lifecycle RETIRED or
   ARCHIVED. `draft` and `pending_verification` are **not** added: no Fleet
   command registers an asset in an unverified state today (assets are
   created usable, and document verification is tracked per document).
   Adding the states with nothing that sets them would be dead vocabulary.
   They need a product decision on asset onboarding (who verifies, against
   which authority) before they are built.
2. **Orders (58.5)** keep their stored vocabulary; `EXECUTION_REQUESTED` is
   added because `POST /orders/{id}/request-execution` produces it. The
   response field `specStatus` maps the rest: AWAITING_APPROVAL=SUBMITTED,
   CONFIRMED and PLANNED=READY_FOR_DISPATCH, IN_PROGRESS=IN_EXECUTION. The
   existing reject command returns the order to DRAFT with the rejection in
   its history, which is the spec's REJECTED -> SUBMITTED (resubmission)
   path; no separate REJECTED row state is stored.
3. **Inspection results (Appendix B)**: new rows are written as
   FAIL_NONCRITICAL / FAIL_CRITICAL; legacy FAIL / CRITICAL_FAIL stay valid
   and are normalized on read (item results are append-only and are never
   rewritten).
4. **Warehouse receipts (58.10)**: receipts are still created EXPECTED. A
   DRAFT receipt needs a "submit/expect" command and route that the spec
   assigns to the Section 59 route work (W4); W2 added the matrix edge
   DRAFT -> EXPECTED | CANCELLED so the command can be added without a
   migration.

## Effects

- No stored row, event name or released API field changes meaning.
- Every status write for these aggregates goes through a guarded command;
  a direct write that skips the matrix is refused (by the repository guard,
  and for assets also by the database trigger).
- Rollback: the W2 migrations are reversible and fold new states back to
  their nearest earlier meaning.

## Update (X1, 2026-12-04)

The partials this ADR recorded are now closed; details and the decisions
taken are in ADR-017 (X1).

| Partial (this ADR) | Closed by |
|---|---|
| 58.7 asset `draft` / `pending_verification` not added | Added (000142): draft creation (`draft:true`), `submit-verification`, `verify`, `reject-verification`; trigger matrix extended. A remediable issue returns the asset to DRAFT rather than BLOCKED (ADR-017 decision 1). |
| 58.10 receipts cannot start in DRAFT (no submit route) | `draft:true` on create and `POST /warehouse-receipts/{id}/submit` (DRAFT -> EXPECTED) with history, audit and outbox. |
| 58.2 providers cannot set themselves unavailable | `POST /internal/fleet-partner/v1/providers/{providerId}/unavailable` / `/available` on the provider self-service surface, same transition as the company routes. |
| 58.5 SUBMITTED / READY_FOR_DISPATCH / IN_EXECUTION derived | Stored as the generated column `spec_status` (000143); `specStatus` output unchanged; `?specStatus=` filter. |
| (W3, 57.5) `quantity_reserved` always 0 | Work-order part reservations (000144). |

The stored vocabularies themselves (decision 1-3 above) are unchanged.
