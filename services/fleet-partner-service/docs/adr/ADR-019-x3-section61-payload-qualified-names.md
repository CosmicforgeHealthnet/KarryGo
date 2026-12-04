# ADR-019 (X3): Payload-qualified Section 61 names, and the Section 61 events Fleet cannot produce

- Status: PROPOSED (work stream X3, 2026-12-04)
- Affected specification: Section 61.1-61.8 (event catalogue)
- Builds on: ADR-005 (signed HTTP transport, Section 61 names), ADR-013 (W7:
  Section 61 names on the wire, stored names in the outbox), ADR-016 (W2:
  state vocabularies)

## Context

X3 compared every name in the Section 61.1-61.8 catalogue with what Fleet
emits. Three kinds of gap remained after W7:

1. The fact is already stored under another name (for example
   `incident.created` for the spec's `incident.reported`,
   `role_binding.created` for `user_roles.changed`). ADR-013 already says:
   keep the stored name, rename on the wire.
2. One stored event covers several catalogue facts at once:
   `organization.approval.decided` is a step completion, a final approval or a
   final rejection; `geofence.triggered` is an entry, an exit or a dwell;
   `tracking_projection.updated` is a creation, a state change, a position
   update, a completion or a cancellation. A plain prefix rename cannot tell
   them apart, and emitting a second stored event for the same change would
   make organization automation rules and webhooks (which key on stored names)
   see one change twice.
3. The catalogue names a state Fleet never enters, so there is no transition to
   attach an event to.

## Decision

1. Kind 1: add the stored name to `exactRenames` in
   `internal/events/section61.go`. Nothing is emitted twice.
2. Kind 2: `internal/events/section61_qualified.go` adds payload-qualified
   rules. `Section61NameFor(storedName, payload)` returns the Section 61 name
   from the stored name AND a field the change already records (decision,
   rule, status, previous status). The outbox's `section61_event_type`, the
   signed HTTP envelope (`Envelope.Wire`) and the Redis stream all call it, so
   every consumer sees the same name. A payload that qualifies nothing falls
   back to the plain rename. Where a rule needs the previous value, the
   emitter now records it in the payload (`previousStatus`,
   `previousBlocking`, `previousEnabled`, `change`, `stepCompleted`); all of
   these are additive fields.
3. Every name a rule can produce is in `section61Produced`; the contract test
   `TestPayloadQualifiedNamesAreCatalogued` fails if one is not, or if a rule's
   source is no longer emitted.
4. Kind 3: listed below. Each is not produced because the state change does
   not exist in Fleet; adding the command or state is product scope, not an
   event-catalogue change.

## Section 61 names not produced, with the reason

| Name | Why not |
| --- | --- |
| `payroll_period.allocations_requested` | A period has no "allocations requested" state. The durable payroll-allocation sweep re-enqueues entry jobs idempotently on every pass while the period is APPROVED or PARTIALLY_POSTED; announcing each pass would repeat the event. The period's next real state (`POSTED`) is announced as `payroll_period.finalized`. |
| `manifest.departed`, `manifest.arrived`, `manifest.reconciled` | The manifest matrix allows CLOSED -> DISPATCHED -> COMPLETED, but no command or worker performs either move, and there is no reconciliation step. Needs depart/arrive/reconcile commands (routes, permissions, risk registry). |
| `packing_unit.staged`, `packing_unit.loaded` | The column allows STAGED and LOADED; no command reaches them. `packing_unit.sealed` IS produced (a unit packed with a seal number is SEALED at creation). |
| `yard_visit.positioned` | IN_YARD/AT_BAY exist in the schema; the yard commands are CHECK_IN, SECURITY_HOLD, RELEASE, CHECK_OUT and SEAL. No positioning command. |
| `pick_wave.cancelled`, `putaway_task.failed` | No cancel/fail transition exists for waves or put-away tasks (an expired put-away lease returns the task to OPEN; that is not a failure). |
| `asset.in_operation`, `asset.maintenance_hold` | No code moves an asset to IN_USE or UNDER_MAINTENANCE. A safety block is announced as `asset.restricted` (stored `asset.blocked`); the shared Fleet-event receivers treat RESTRICTED exactly as they treated BLOCKED. |
| `asset.pending_verification`, `warehouse_receipt.created`, `transport_order.ready_for_dispatch` | Depend on states stream X1 is adding (asset PENDING_VERIFICATION, receipt DRAFT, order stored statuses). The order rule already maps READY_FOR_DISPATCH, so the name is produced as soon as X1 stores that status. |
| `operational_restriction.expired`, `verification.expired` | Restrictions have no expiry column; Fleet stores no verification expiry (verification-compliance-service owns it and sends no expiry decision). |
| `proof.superseded` | Proof records are never superseded in Fleet. |
| `automation_execution.approval_required` | Approval is required per automation RULE (`automation_rule.approval_required`), never per execution. |

## Consequences

- Consumers see the spec names; automation rules, webhooks and analytics keep
  keying on the stored names unchanged.
- A renamed wire name changes what an existing HTTP consumer receives for
  that fact: `asset.blocked` -> `asset.restricted`,
  `provider_membership.removed` -> `provider_membership.ended`,
  `provider_membership.association_accepted` -> `provider_membership.accepted`.
  The shared receiver (`shared/go/fleetevents`) already maps RESTRICTED and
  ENDED to the same restriction decisions it applied to BLOCKED and REMOVED.
- `verification.*` events are Fleet relaying verification-compliance-service's
  decision about the organization, in the transaction that records it; they
  carry `subjectType=ORGANIZATION` and `requirement=ORGANIZATION_VERIFICATION`.
- `trip_projection.*`: a heartbeat that changes neither the trip state nor
  its position stays `trip_projection.updated`.
- Geofence dwell is evaluated on each position the execution service sends
  (the existing durable `section16.geofence.evaluate` job), not by a timer: a
  vehicle that stops sending positions inside a fence is not reported as
  dwelling, because Fleet has no evidence of where it is.
