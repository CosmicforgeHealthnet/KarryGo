# Runbook: unsafe asset reported

Safety beats throughput: an asset reported unsafe must stop receiving work until inspected.

## Signals

- A safety report: `POST /fleet-partner/v1/safety/reports` (list `GET /fleet-partner/v1/safety/reports`).
- A breakdown: `GET /fleet-partner/v1/breakdowns`, or a failed inspection
  (`POST /fleet-partner/v1/inspections/:inspectionId/complete` with a failing result).
- Provider safety declines: `fleet_partner_safety_declines_total`,
  `fleet_partner_assignment_declines_total{category=...}`.

## Act (organization operator)

1. Restrict the asset so eligibility refuses it for new work:
   `POST /fleet-partner/v1/compliance/restrictions` (subject type `ASSET`). Eligibility checks
   restrictions at assignment and again at acceptance, so pending offers are also refused.
2. Remove it from the current provider: `POST /fleet-partner/v1/assets/:assetId/unassign-provider`.
3. Work in flight: let the provider stop safely; reassign through dispatch
   (reassignment cases are opened automatically on decline/expiry).
4. Open maintenance: a work order from the report/breakdown (Section 18), and an inspection
   before return to service.
5. If the asset will not return: `POST /fleet-partner/v1/assets/:assetId/retire` (or `/archive`).

## Release

Clear the restriction only after a passing inspection:
`POST /fleet-partner/v1/compliance/restrictions/:restrictionId/clear`; resolve the report
`POST /fleet-partner/v1/safety/reports/:reportId/resolve`.

## Backlog view

`fleet_partner_compliance_backlog{subject_type="ASSET",state=...}` and
`fleet_partner_maintenance_backlog{kind,priority}`.
