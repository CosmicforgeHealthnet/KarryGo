# ADR-017 (X1): closing the Section 57.5 / 58 partials

- Status: PROPOSED (work stream X1, 2026-12-04)
- Affected specification: Sections 57.5, 58.2, 58.5, 58.7, 58.10, 66
  (ASSET-001, MNT-002, WH-001..WH-003)
- Supersedes the "not added" parts of ADR-016 (W2) listed below.

## Context

ADR-016 left five rows partial: asset `draft` / `pending_verification`,
DRAFT warehouse receipts, provider-initiated temporary unavailability, three
order states derived rather than stored, and parts with no reservation
(`inventory_balances.quantity_reserved` always 0). X1 builds each of them.
The choices below are the ones a reader could reasonably have made
differently.

## Decisions

1. **Assets (58.7).** `DRAFT` and `PENDING_VERIFICATION` are values of the
   existing `operational_status` column (migration 000147), with the
   transition trigger and Go matrix extended: DRAFT -> PENDING_VERIFICATION
   (`POST /assets/{id}/submit-verification`, `assets.manage`; needs a
   registration reference, an ownership type and at least one current asset
   document), PENDING_VERIFICATION -> AVAILABLE
   (`POST /assets/{id}/verify`, `compliance.manage`; no expired document,
   no uncovered safety block) and PENDING_VERIFICATION -> DRAFT
   (`POST /assets/{id}/reject-verification`, `compliance.manage`, reason
   required). The submitter can never verify or reject (four eyes). No
   operational state leads back into DRAFT or PENDING_VERIFICATION.
   - **Default creation unchanged.** `POST /assets` without `draft:true`
     creates an AVAILABLE asset exactly as before; the initial status is
     never taken from `operationalStatus` in the request. Existing callers
     keep working; draft onboarding is opt-in.
   - **Remediable issue -> DRAFT, not RESTRICTED.** The spec lists
     `pending_verification -> restricted` for a remediable document issue.
     In Fleet `restricted` is BLOCKED, whose only exit is the authorized
     return to service to AVAILABLE; that would let an asset that was never
     verified become usable. A rejection therefore returns the asset to
     DRAFT with the reason stored (`verification_rejection_reason`), event
     `asset.verification_rejected.v1`.
   - **Safety blocks on unverified assets.** A defect, inspection or
     decline block on a DRAFT / PENDING_VERIFICATION asset records the
     safety block but leaves the status unchanged (the asset is not in
     operation); verification is refused while a block is uncovered.
   - Unverified assets are refused by reservation and are hard-blocked in
     eligibility (`ASSET_DRAFT`, `ASSET_PENDING_VERIFICATION`).
   - Rollback folds unverified assets to OUT_OF_SERVICE, never AVAILABLE.
2. **Warehouse receipts (58.10).** `draft:true` on `POST
   /warehouse-receipts` creates the receipt in DRAFT (event
   `warehouse_receipt.created.v1`); `POST /warehouse-receipts/{id}/submit`
   moves DRAFT -> EXPECTED with status history, audit and
   `warehouse_receipt.expected.v1`. Without the flag receipts still start
   EXPECTED, and the legacy direct-stock receipt is unchanged. No migration
   was needed (DRAFT was already in the CHECK and the matrix).
3. **Provider self-service unavailability (58.2).** Mounted on the existing
   provider self-service internal surface (`SelfResolver`): `POST
   /internal/fleet-partner/v1/providers/{providerId}/unavailable` and
   `/available`. They call the same `SetTemporarilyUnavailable` /
   `ClearTemporaryUnavailability` transition as the company routes; the
   actor is `platform_service` / `provider:<providerId>`. A provider may
   clear only an unavailability they set themselves; one set by the company
   stays until the company (or its end time) clears it. If-Match is
   optional for the provider (their app holds no membership version); the
   from-status guard still applies.
4. **Order states (58.5).** Stored as `spec_status`, a STORED generated
   column over `status` (migration 000148). It is backfilled for every row
   by the migration, cannot drift from `status`, and uses exactly the
   mapping the API already returned, so `specStatus` output is identical. A
   test proves column == `models.SpecStatus` for every stored status.
   `GET /orders?specStatus=` filters on it. Stored rather than renaming the
   released vocabulary, for the reasons in ADR-016.
5. **Parts reservations (57.5).** New `work_order_part_reservations`
   (000149) on top of `inventory_balances`: `POST
   /maintenance/work-orders/{id}/parts` reserves (approved, unfinished work
   orders only), `.../parts/{reservationId}/issue` consumes (work in
   progress only; an ISSUE stock movement against the work order),
   `.../parts/{reservationId}/release` unreserves. Completing or cancelling
   the work order releases whatever is still reserved in the same
   transaction. Concurrency: every balance write is one guarded UPDATE of
   the (location, part) row (`quantity_on_hand - quantity_reserved >= q`),
   under a lock order work order -> reservation -> part -> balance; the
   existing CHECK `quantity_reserved <= quantity_on_hand` also stops a free
   stock issue from taking reserved units. A request that free stock cannot
   cover gets `409 inventory_insufficient` (the backorder signal; no
   backorder record is created, because nothing in Fleet consumes one).

## Effects

- All five ADR-016 partials are closed; no released row, event or field
  changes meaning.
- New events (catalogued, AsyncAPI regenerated): `asset.pending_verification`,
  `asset.verification_rejected`, `warehouse_receipt.created`,
  `work_order.part_reserved`, `work_order.part_issued`,
  `work_order.part_released`. Verification reuses `asset.available`.
- Rollback: 000147-000149 are reversible (see their down files).
