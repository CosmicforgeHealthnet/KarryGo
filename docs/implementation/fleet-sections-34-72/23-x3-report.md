# X3 report: every Section 61 event Fleet can produce is emitted (Sections 61.1-61.8)

Branch `fleet-close-x3`, based on staging `3c966170`. Only fleet-partner-service and docs were changed.
Authoritative name list: the Section 61.1-61.8 tables in the spec text (`C:/tmp/fleet-spec-v2.txt`), 289 names
after expanding every `a|b|c` group. Section 61.9 / EVT-003/EVT-004 (schema version, backfill) are X5's.

## How the gaps were closed (and why nothing is emitted twice)

1. **New emitters** where the state change existed but announced nothing. Each is written with the transactional
   outbox in the same transaction as the change (`events.DomainPublisher.Publish(ctx, tx, ...)`).
2. **ADR-013 renames** where Fleet already stored the fact under another name: one more line in `exactRenames`
   (`internal/events/section61.go`). The stored name (used by automation rules, webhooks and analytics) is unchanged.
3. **Payload-qualified names (new, ADR-019)** where ONE stored event is several catalogue facts (an approval decision
   is a step completion, an approval or a rejection; a geofence trigger is an entry, exit or dwell; a tracking update is
   a creation, state change, position update, completion or cancellation). `events.Section61NameFor(stored, payload)`
   picks the Section 61 name from a field the change already records. It is used by the outbox column
   `section61_event_type`, the signed HTTP envelope (`Envelope.Wire`) and the Redis stream, so all consumers agree.
   Where a rule needs the previous value, the emitter now records it (additive payload fields: `previousStatus`,
   `previousBlocking`, `previousEnabled`, `change`, `stepCompleted`, `decision`, `step`).
4. **Not produced**: 15 names whose state Fleet never enters, and 3 that depend on states stream X1 is adding. Each is
   listed in ADR-019 with the reason.

## Step 1: the table (spec name -> emitted? -> where -> action)

Counts: existing 153, X3 new emitter 30, X3 rename 33, X3 payload-qualified 43, existing dynamic family 12,
X1 3, not produced 15 (total 289). "dynamic" means the name is built at runtime from a status/command
(`"family." + strings.ToLower(x) + ".v1"`); "qualified" means the payload-qualified rule given in the action column.

| Sec | Name | Emitted | Where | Action |
| --- | --- | --- | --- | --- |
| 61.1 | `organization.created` | yes | `features/organizations/usecases/onboarding_service.go:433` | existing |
| 61.1 | `organization.submitted` | yes | `features/organizations/usecases/onboarding_service.go:652` | X3 wire rename (ADR-013): stored organization.business_submitted |
| 61.1 | `organization.activated` | yes | `features/organizations/usecases/onboarding_service.go:658` | existing |
| 61.1 | `organization.restricted` | yes | `features/organizations/usecases/onboarding_service.go:664` | existing |
| 61.1 | `organization.suspended` | yes | `features/organizations/usecases/onboarding_service.go:660` | existing |
| 61.1 | `organization.closed` | yes | `features/organizations/usecases/closure.go:345` | existing |
| 61.1 | `branch.created` | yes | `features/organizations/usecases/structure.go:153` | existing |
| 61.1 | `branch.updated` | yes | `features/organizations/usecases/structure.go:223` | existing |
| 61.1 | `branch.activated` | yes | `features/organizations/usecases/structure.go:251` | X3 new emitter |
| 61.1 | `branch.deactivated` | yes | `features/organizations/usecases/structure.go:253` | X3 new emitter |
| 61.1 | `organization_user.invited` | yes | `features/staff/usecases/staff_service.go:324` | existing |
| 61.1 | `organization_user.activated` | yes | `features/staff/usecases/staff_service.go:236` | existing |
| 61.1 | `organization_user.suspended` | yes | `features/staff/usecases/membership_flows.go:149` | existing |
| 61.1 | `organization_user.reactivated` | yes | `features/staff/usecases/membership_flows.go:152` | existing |
| 61.1 | `user_roles.changed` | yes | `features/staff/usecases/membership_flows.go:291` | X3 wire rename (ADR-013): stored role_binding.created |
| 61.1 | `approval.requested` | yes | `features/approvals/usecases/service.go:43` | existing |
| 61.1 | `approval.step_completed` | yes | qualified | X3 payload-qualified name: organization.approval.decided + stepCompleted (new payload field) |
| 61.1 | `approval.approved` | yes | qualified | X3 payload-qualified name: organization.approval.decided + status |
| 61.1 | `approval.rejected` | yes | qualified | X3 payload-qualified name: organization.approval.decided + status |
| 61.1 | `approval.expired` | yes | `features/approvals/usecases/service.go:995` | existing |
| 61.2 | `provider_membership.invited` | yes | `features/providers/usecases/provider_service.go:409` | existing |
| 61.2 | `provider_membership.accepted` | yes | `features/providers/usecases/lifecycle.go:33` | X3 wire rename (ADR-013): stored organization.provider.association_accepted |
| 61.2 | `provider_membership.activated` | yes | `features/providers/usecases/lifecycle.go:254` | existing |
| 61.2 | `provider_membership.suspended` | yes | `features/providers/usecases/lifecycle.go:347` | existing |
| 61.2 | `provider_membership.reactivated` | yes | `features/providers/usecases/lifecycle.go:349` | existing |
| 61.2 | `provider_membership.ending` | yes | `features/providers/usecases/lifecycle.go:351` | existing |
| 61.2 | `provider_membership.ended` | yes | `features/providers/usecases/lifecycle.go:357` | X3 wire rename (ADR-013): stored organization.provider.removed |
| 61.2 | `provider_service_role.changed` | yes | `features/providers/usecases/administration.go:284` | X3 wire rename (ADR-013): stored organization.provider.capabilities_changed |
| 61.2 | `provider_branch.changed` | yes | `features/providers/usecases/branch_assignments.go:22` | existing |
| 61.2 | `provider_asset.changed` | yes | `features/assets/usecases/service.go:376` | X3 new emitter |
| 61.2 | `shift.created` | yes | `features/workforce/usecases/service.go:375` | existing |
| 61.2 | `shift.published` | yes | `features/workforce/usecases/service.go:443` | existing |
| 61.2 | `shift.started` | yes | `features/workforce/usecases/service.go:546` | existing |
| 61.2 | `shift.ended` | yes | `features/workforce/usecases/service.go:548` | existing |
| 61.2 | `shift.cancelled` | yes | `features/workforce/usecases/service.go:550` | existing |
| 61.2 | `leave.requested` | yes | `features/workforce/usecases/service.go:581` | X3 wire rename (ADR-013): stored leave.created |
| 61.2 | `leave.decided` | yes | `features/workforce/usecases/service.go:646` | existing |
| 61.2 | `training.enrolled` | yes | `features/workforce/usecases/templates_enrollments.go:333` | X3 wire rename (ADR-013): stored training.assigned |
| 61.2 | `training.completed` | yes | `features/workforce/usecases/service.go:913` | existing |
| 61.2 | `training.expired` | yes | `features/workforce/usecases/workers.go:80` | existing |
| 61.2 | `provider_performance.snapshot_created` | yes | `features/workforce/usecases/performance.go:78` | X3 wire rename (ADR-013): stored performance_snapshot.generated |
| 61.3 | `organization_offer.received` | yes | `features/marketplace/usecases/opportunity.go:371` | existing |
| 61.3 | `organization_offer.reserved` | yes | `features/marketplace/usecases/offer_response.go:238` | existing |
| 61.3 | `organization_offer.accepted` | yes | `features/marketplace/usecases/offer_lifecycle.go:60` | existing |
| 61.3 | `organization_offer.rejected` | yes | `features/marketplace/usecases/dispatcher.go:333` | X3 wire rename (ADR-013): stored organization.request.declined |
| 61.3 | `organization_offer.expired` | yes | `features/marketplace/usecases/event_ingestion.go:471` | existing |
| 61.3 | `organization_offer.cancelled` | yes | `features/marketplace/usecases/event_ingestion.go:469` | existing |
| 61.3 | `assignment.created` | yes | `features/marketplace/usecases/assign.go:192` | existing |
| 61.3 | `assignment.accepted` | yes | `features/marketplace/usecases/assignment_service.go:333` | existing |
| 61.3 | `assignment.declined` | yes | `features/marketplace/usecases/assignment_service.go:552` | existing |
| 61.3 | `assignment.expired` | yes | `features/marketplace/usecases/assign.go:274` | existing |
| 61.3 | `assignment.cancelled` | yes | `features/marketplace/usecases/assign.go:646` | existing |
| 61.3 | `assignment.starting` | yes | `features/marketplace/usecases/execution.go:198` | X3 wire rename (ADR-013): stored organization.assignment.execution_requested |
| 61.3 | `assignment.active` | yes | `features/marketplace/usecases/trip_lifecycle.go:163` | X3 wire rename (ADR-013): stored organization.assignment.started |
| 61.3 | `assignment.completed` | yes | `features/marketplace/usecases/trip_lifecycle.go:165` | existing |
| 61.3 | `trip_projection.created` | yes | qualified | X3 payload-qualified name: tracking_projection.updated + change (new field) |
| 61.3 | `trip_projection.state_changed` | yes | qualified | X3 payload-qualified name: tracking_projection.updated + change |
| 61.3 | `trip_projection.location_updated` | yes | qualified | X3 payload-qualified name: tracking_projection.updated + change |
| 61.3 | `trip_projection.completed` | yes | qualified | X3 payload-qualified name: tracking_projection.updated + change |
| 61.3 | `trip_projection.cancelled` | yes | qualified | X3 payload-qualified name: tracking_projection.updated + change |
| 61.3 | `projection.gap_detected` | yes | `features/tracking/usecases/service.go:211` | existing |
| 61.3 | `projection.reconciled` | yes | `features/tracking/usecases/service.go:213` | existing |
| 61.3 | `rescue_case.opened` | yes | `features/dispatch/usecases/rescue.go:133` | existing |
| 61.3 | `rescue_case.assigned` | yes | `features/dispatch/usecases/rescue.go:276` | existing |
| 61.3 | `rescue_case.resolved` | yes | `features/dispatch/usecases/rescue.go:329` | existing |
| 61.4 | `customer.created` | yes | `features/crm/usecases/events.go:12` | existing |
| 61.4 | `customer.updated` | yes | `features/crm/usecases/events.go:13` | existing |
| 61.4 | `customer.credit_hold_created` | yes | qualified | X3 payload-qualified name: organization.customer_credit.hold_changed + blocking/previousBlocking (new field) |
| 61.4 | `customer.credit_hold_lifted` | yes | qualified | X3 payload-qualified name: organization.customer_credit.hold_changed + blocking/previousBlocking |
| 61.4 | `lead.created` | yes | `features/crm/usecases/leads.go:26` | existing |
| 61.4 | `lead.qualified` | yes | qualified | X3 payload-qualified name: organization.sales_lead.status_changed + status |
| 61.4 | `lead.converted` | yes | `features/crm/usecases/leads.go:30` | existing |
| 61.4 | `lead.lost` | yes | qualified | X3 payload-qualified name: organization.sales_lead.status_changed + status DISQUALIFIED |
| 61.4 | `quotation.created` | yes | `features/crm/usecases/events.go:30` | existing |
| 61.4 | `quotation.submitted` | yes | `features/crm/usecases/events.go:31` | existing |
| 61.4 | `quotation.accepted` | yes | `features/crm/usecases/events.go:35` | existing |
| 61.4 | `quotation.rejected` | yes | `features/crm/usecases/events.go:36` | existing |
| 61.4 | `quotation.expired` | yes | `features/crm/usecases/events.go:37` | existing |
| 61.4 | `contract.created` | yes | `features/crm/usecases/events.go:41` | existing |
| 61.4 | `contract.activated` | yes | `features/crm/usecases/events.go:44` | existing |
| 61.4 | `contract.suspended` | yes | `features/crm/usecases/events.go:45` | existing |
| 61.4 | `contract.expired` | yes | `features/crm/usecases/events.go:48` | existing |
| 61.4 | `contract.amendment_created` | yes | `features/crm/usecases/events.go:51` | existing |
| 61.4 | `sla.created` | yes | `features/crm/usecases/events.go:53` | existing |
| 61.4 | `sla.updated` | yes | `features/crm/usecases/events.go:56` | X3 new emitter |
| 61.4 | `sla.breached` | yes | qualified | X3 payload-qualified name: organization.sla.outcome_recorded + outcome MISSED |
| 61.4 | `transport_order.created` | yes | `features/orders/usecases/service.go:601` | existing |
| 61.4 | `transport_order.submitted` | yes | `features/orders/usecases/lifecycle.go:445` | existing |
| 61.4 | `transport_order.approved` | yes | `features/orders/usecases/lifecycle.go:189` | existing |
| 61.4 | `transport_order.planned` | yes | `app/private_order_lifecycle.go:107` | existing |
| 61.4 | `transport_order.ready_for_dispatch` | X1 |  | X1 (state added by stream X1); qualified rule already maps READY_FOR_DISPATCH |
| 61.4 | `transport_order.execution_requested` | yes | `features/orders/usecases/request_execution.go:105` | existing |
| 61.4 | `transport_order.in_execution` | yes | qualified | X3 payload-qualified name: organization.orders.order.status_changed + status IN_PROGRESS |
| 61.4 | `transport_order.completed` | yes | qualified | X3 payload-qualified name: organization.orders.order.status_changed + status COMPLETED |
| 61.4 | `transport_order.cancelled` | yes | `features/orders/usecases/service.go:831` | existing |
| 61.4 | `shipment.created` | yes | `features/shipments/usecases/service.go:314` | existing |
| 61.4 | `shipment.ready` | yes | `features/shipments/usecases/lifecycle.go:126` | existing |
| 61.4 | `shipment.manifested` | yes | `app/manifests_wiring.go:71` | existing |
| 61.4 | `shipment.picked_up` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.in_transit` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.at_hub` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.out_for_delivery` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.delivered` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.delivery_failed` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.returning` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.returned` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `shipment.exception` | yes | qualified | X3 payload-qualified name: shipment.status_projected + status |
| 61.4 | `package.created` | yes | `features/packages/usecases/service.go:149` | existing |
| 61.4 | `package.scanned` | yes | `features/packages/usecases/service.go:340` | existing |
| 61.4 | `package.loaded` | yes | qualified | X3 payload-qualified name: package.status_changed + status |
| 61.4 | `package.unloaded` | yes | qualified | X3 payload-qualified name: package.status_changed + status/previousStatus |
| 61.4 | `package.delivered` | yes | qualified | X3 payload-qualified name: package.status_changed + status |
| 61.4 | `package.exception` | yes | `features/packages/usecases/service.go:236` | X3 wire rename (ADR-013): stored package.exception_recorded |
| 61.4 | `manifest.created` | yes | `features/manifests/usecases/service.go:105` | existing |
| 61.4 | `manifest.closed` | yes | `features/manifests/usecases/service.go:316` | existing |
| 61.4 | `manifest.departed` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.4 | `manifest.arrived` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.4 | `manifest.reconciled` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.5 | `route_plan.created` | yes | `features/routes/usecases/service.go:191` | existing |
| 61.5 | `route_plan.optimization_requested` | yes | `features/routes/usecases/workers.go:64` | existing |
| 61.5 | `route_plan.optimized` | yes | `features/routes/usecases/workers.go:182` | existing |
| 61.5 | `route_plan.approved` | yes | dynamic | existing dynamic family: routes/usecases/service.go `route_plan.`+status (ApproveRoute) |
| 61.5 | `route_plan.published` | yes | `features/routes/usecases/service.go:487` | existing |
| 61.5 | `route_plan.reoptimization_requested` | yes | `features/routes/usecases/service.go:531` | X3 wire rename (ADR-013): stored route_plan.replanned |
| 61.5 | `geofence.created` | yes | `features/dispatch/usecases/control.go:180` | existing |
| 61.5 | `geofence.updated` | yes | `features/dispatch/usecases/control.go:240` | existing |
| 61.5 | `geofence.entered` | yes | qualified | X3 payload-qualified name: geofence.triggered + eventRule ENTER |
| 61.5 | `geofence.exited` | yes | qualified | X3 payload-qualified name: geofence.triggered + eventRule EXIT |
| 61.5 | `geofence.dwell_exceeded` | yes | qualified | X3 payload-qualified name: geofence.triggered + eventRule DWELL |
| 61.5 | `asset.created` | yes | `features/assets/usecases/service.go:185` | existing |
| 61.5 | `asset.pending_verification` | X1 |  | X1 (state added by stream X1) |
| 61.5 | `asset.available` | yes | `features/assets/usecases/reservations.go:186` | existing |
| 61.5 | `asset.reserved` | yes | `features/assets/usecases/reservations.go:93` | existing |
| 61.5 | `asset.assigned` | yes | `features/assets/usecases/service.go:354` | existing |
| 61.5 | `asset.in_operation` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.5 | `asset.restricted` | yes | `features/assets/usecases/defects.go:64` | X3 wire rename (ADR-013): stored asset.blocked |
| 61.5 | `asset.maintenance_hold` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.5 | `asset.returned_to_service` | yes | `features/maintenance/usecases/service.go:492` | existing |
| 61.5 | `asset.retired` | yes | `features/assets/usecases/service.go:266` | existing |
| 61.5 | `inspection.started` | yes | `features/inspections/usecases/service.go:171` | X3 new emitter |
| 61.5 | `inspection.item_recorded` | yes | `features/inspections/usecases/items.go:116` | existing |
| 61.5 | `inspection.completed` | yes | `features/inspections/usecases/service.go:330` | existing |
| 61.5 | `asset_defect.reported` | yes | `features/assets/usecases/defects.go:29` | existing |
| 61.5 | `asset_defect.updated` | yes | `features/assets/usecases/defects.go:169` | X3 wire rename (ADR-013): stored defect.deferred / defect.repair_started |
| 61.5 | `asset_defect.resolved` | yes | `features/assets/usecases/defects.go:208` | existing |
| 61.5 | `work_order.created` | yes | `features/assets/usecases/defects.go:44` | existing |
| 61.5 | `work_order.submitted` | yes |  | X3 wire rename (ADR-013): stored work_order.pending_approval |
| 61.5 | `work_order.approved` | yes | `features/maintenance/usecases/service.go:362` | existing |
| 61.5 | `work_order.scheduled` | yes | dynamic | existing dynamic family: maintenance/usecases/service.go `work_order.`+status |
| 61.5 | `work_order.started` | yes |  | X3 wire rename (ADR-013): stored work_order.in_progress |
| 61.5 | `work_order.waiting_parts` | yes | dynamic | existing dynamic family: maintenance/usecases/service.go `work_order.`+status |
| 61.5 | `work_order.completed` | yes | `features/maintenance/usecases/service.go:376` | existing |
| 61.5 | `work_order.returned_to_service` | yes | `features/maintenance/usecases/service.go:489` | X3 new emitter |
| 61.5 | `work_order.cancelled` | yes | dynamic | existing dynamic family: maintenance/usecases/service.go `work_order.`+status |
| 61.5 | `stock.moved` | yes | qualified | X3 payload-qualified name: stock_movement.recorded + movementType |
| 61.5 | `stock.adjusted` | yes | qualified | X3 payload-qualified name: stock_movement.recorded + movementType ADJUST* |
| 61.5 | `stock.reorder_threshold_reached` | yes | `features/assets/usecases/operations.go:232` | X3 wire rename (ADR-013): stored part.reorder_required |
| 61.5 | `fuel_transaction.recorded` | yes | `features/fuel/usecases/service.go:112` | X3 wire rename (ADR-013): stored fuel_record.created |
| 61.5 | `fuel_transaction.decided` | yes |  | X3 wire rename (ADR-013): stored fuel_record.approved/rejected |
| 61.5 | `fuel_transaction.anomaly_detected` | yes | `features/fuel/usecases/anomalies.go:19` | existing |
| 61.6 | `verification.submitted` | yes | `features/organizations/usecases/submission_activation.go:242` | X3 new emitter |
| 61.6 | `verification.processing` | yes | `features/organizations/usecases/verification_outcome.go:53` | X3 new emitter |
| 61.6 | `verification.approved` | yes | `features/organizations/usecases/verification_outcome.go:55` | X3 new emitter |
| 61.6 | `verification.rejected` | yes | `features/organizations/usecases/verification_outcome.go:57` | X3 new emitter |
| 61.6 | `verification.expired` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.6 | `verification.revoked` | yes | `features/organizations/usecases/verification_outcome.go:49` | X3 new emitter |
| 61.6 | `operational_restriction.created` | yes | `features/compliance/usecases/service.go:333` | X3 wire rename (ADR-013): stored restriction.applied |
| 61.6 | `operational_restriction.lifted` | yes | `features/compliance/usecases/service.go:560` | X3 wire rename (ADR-013): stored restriction.cleared |
| 61.6 | `operational_restriction.expired` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.6 | `incident.reported` | yes | `features/safety/operations.go:235` | X3 wire rename (ADR-013): stored incident.created |
| 61.6 | `incident.triaged` | yes | `features/safety/lifecycle.go:104` | existing |
| 61.6 | `incident.contained` | yes | `features/safety/lifecycle.go:134` | existing |
| 61.6 | `incident.investigation_started` | yes | `features/safety/lifecycle.go:181` | existing |
| 61.6 | `incident.corrective_action_started` | yes | `features/safety/lifecycle.go:322` | existing |
| 61.6 | `incident.resolved` | yes | `features/safety/lifecycle.go:358` | existing |
| 61.6 | `incident.closed` | yes | `features/safety/lifecycle.go:379` | existing |
| 61.6 | `incident.escalated` | yes | `features/safety/lifecycle.go:151` | existing |
| 61.6 | `corrective_action.created` | yes | `features/safety/operations.go:400` | existing |
| 61.6 | `corrective_action.overdue` | yes | `features/safety/operations_workers.go:80` | existing |
| 61.6 | `corrective_action.completed` | yes | dynamic | existing dynamic family: safety/operations.go `corrective_action.`+status |
| 61.6 | `claim.created` | yes | `features/financeops/usecases/expenses.go:358` | existing |
| 61.6 | `claim.submitted` | yes | qualified | X3 payload-qualified name: claim.updated + status/previousStatus (new field) |
| 61.6 | `claim.approved` | yes | qualified | X3 payload-qualified name: claim.updated + status |
| 61.6 | `claim.rejected` | yes | qualified | X3 payload-qualified name: claim.updated + status |
| 61.6 | `claim.settled` | yes | qualified | X3 payload-qualified name: claim.updated + status |
| 61.6 | `claim.closed` | yes | qualified | X3 payload-qualified name: claim.updated + status |
| 61.6 | `proof.submitted` | yes | `features/proof/usecases/service.go:282` | X3 wire rename (ADR-013): stored proof_record.created |
| 61.6 | `proof.verified` | yes | `features/proof/usecases/verification.go:94` | existing |
| 61.6 | `proof.rejected` | yes | `features/proof/usecases/verification.go:96` | existing |
| 61.6 | `proof.superseded` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.7 | `warehouse_receipt.created` | X1 |  | X1 (state added by stream X1) |
| 61.7 | `warehouse_receipt.expected` | yes | `features/warehouse/usecases/inbound_outbound.go:216` | existing |
| 61.7 | `warehouse_receipt.arrived` | yes | `features/warehouse/usecases/inbound_outbound.go:292` | existing |
| 61.7 | `warehouse_receipt.receiving` | yes | `features/warehouse/usecases/inbound_outbound.go:313` | existing |
| 61.7 | `warehouse_receipt.exception` | yes | `features/warehouse/usecases/inbound_outbound.go (receipt command)` | existing |
| 61.7 | `warehouse_receipt.received` | yes | `features/warehouse/usecases/inbound_outbound.go:317` | existing |
| 61.7 | `warehouse_receipt.putaway_started` | yes | `features/warehouse/usecases/inbound_outbound.go:366` | existing |
| 61.7 | `warehouse_receipt.completed` | yes | `features/warehouse/usecases/inbound_outbound.go:368` | existing |
| 61.7 | `warehouse_receipt.cancelled` | yes | `features/warehouse/usecases/inbound_outbound.go:377` | existing |
| 61.7 | `putaway_task.created` | yes | `features/warehouse/usecases/inbound_outbound.go:361` | X3 new emitter |
| 61.7 | `putaway_task.claimed` | yes | `features/warehouse/usecases/inbound_outbound.go:625` | existing |
| 61.7 | `putaway_task.completed` | yes | `features/warehouse/usecases/inbound_outbound.go:711` | existing |
| 61.7 | `putaway_task.failed` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.7 | `pick_wave.created` | yes | `features/warehouse/usecases/inbound_outbound.go:771` | X3 new emitter |
| 61.7 | `pick_wave.released` | yes | `features/warehouse/usecases/inbound_outbound.go:803` | existing |
| 61.7 | `pick_wave.completed` | yes | `features/warehouse/usecases/inbound_outbound.go:1018` | existing |
| 61.7 | `pick_wave.cancelled` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.7 | `pick_task.created` | yes | `features/warehouse/usecases/inbound_outbound.go:795` | X3 new emitter |
| 61.7 | `pick_task.claimed` | yes | `features/warehouse/usecases/inbound_outbound.go:871` | existing |
| 61.7 | `pick_task.completed` | yes | dynamic | existing dynamic family: warehouse/usecases/inbound_outbound.go `pick_task.`+status |
| 61.7 | `pick_task.short` | yes | dynamic | existing |
| 61.7 | `packing_unit.created` | yes | `features/warehouse/usecases/inbound_outbound.go:1095` | existing |
| 61.7 | `packing_unit.sealed` | yes | `features/warehouse/usecases/inbound_outbound.go:1101` | X3 new emitter |
| 61.7 | `packing_unit.staged` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.7 | `packing_unit.loaded` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.7 | `dock_appointment.created` | yes | `features/warehouse/usecases/operations.go:43` | existing |
| 61.7 | `dock_appointment.confirmed` | yes | dynamic | existing dynamic family: warehouse/usecases/operations.go `dock_appointment.`+status (UPDATE) |
| 61.7 | `dock_appointment.checked_in` | yes | dynamic | existing dynamic family: warehouse/usecases/operations.go CHECK_IN |
| 61.7 | `dock_appointment.started` | yes |  | X3 wire rename (ADR-013): stored dock_appointment.loading/unloading |
| 61.7 | `dock_appointment.completed` | yes | dynamic | existing dynamic family: warehouse/usecases/operations.go COMPLETE |
| 61.7 | `dock_appointment.cancelled` | yes | dynamic | existing dynamic family: warehouse/usecases/operations.go UPDATE to CANCELLED |
| 61.7 | `yard_visit.created` | yes | `features/warehouse/usecases/operations.go:126` | existing |
| 61.7 | `yard_visit.checked_in` | yes |  | X3 wire rename (ADR-013): stored yard_visit.check_in |
| 61.7 | `yard_visit.positioned` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.7 | `yard_visit.checked_out` | yes |  | X3 wire rename (ADR-013): stored yard_visit.check_out |
| 61.7 | `yard.gate_event_recorded` | yes | `features/warehouse/usecases/inbound_outbound.go:1185` | existing |
| 61.8 | `invoice.created` | yes | `features/financeops/usecases/invoices.go:65` | existing |
| 61.8 | `invoice.pending_approval` | yes | `features/financeops/models/rules.go:162` | existing |
| 61.8 | `invoice.approved` | yes | `features/financeops/models/rules.go:164` | existing |
| 61.8 | `invoice.issued` | yes | `features/financeops/models/rules.go:168` | existing |
| 61.8 | `invoice.partially_paid` | yes | `see report` | X3 new emitter |
| 61.8 | `invoice.paid` | yes | `see report` | X3 new emitter |
| 61.8 | `invoice.overdue` | yes | `features/financeops/models/rules.go:174` | existing |
| 61.8 | `invoice.voided` | yes | `features/financeops/models/rules.go:172` | existing |
| 61.8 | `invoice.credited` | yes | `features/financeops/usecases/invoices.go:414` | X3 new emitter |
| 61.8 | `expense.created` | yes | `features/financeops/usecases/expenses.go:42` | existing |
| 61.8 | `expense.submitted` | yes | `features/financeops/models/rules.go:229` | X3 new emitter |
| 61.8 | `expense.decided` | yes | `features/financeops/models/rules.go:231` | X3 wire rename (ADR-013): stored expense.approved |
| 61.8 | `expense.paid` | yes | `features/financeops/usecases/workers.go:211` | X3 new emitter |
| 61.8 | `expense.rejected` | yes | `features/financeops/models/rules.go:233` | X3 new emitter |
| 61.8 | `payroll_period.created` | yes | `features/financeops/usecases/payroll.go:159` | existing |
| 61.8 | `payroll_period.calculated` | yes | `features/financeops/usecases/payroll.go:237` | existing |
| 61.8 | `payroll_period.approved` | yes | `features/financeops/usecases/payroll.go:293` | existing |
| 61.8 | `payroll_period.allocations_requested` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.8 | `payroll_period.finalized` | yes | `features/financeops/usecases/payroll.go:432` | X3 wire rename (ADR-013): stored payroll_period.posted |
| 61.8 | `wallet_allocation.requested` | yes | `features/companywallet/usecases/allocations.go:222` | existing |
| 61.8 | `wallet_allocation.approved` | yes | qualified | X3 payload-qualified name: organization.provider_allocation.decided + status APPROVED |
| 61.8 | `wallet_allocation.submitted` | yes | `features/companywallet/usecases/workers.go:226` | X3 new emitter |
| 61.8 | `wallet_allocation.succeeded` | yes | `features/companywallet/usecases/workers.go:186` | X3 wire rename (ADR-013): stored organization.provider_allocation.confirmed |
| 61.8 | `wallet_allocation.failed` | yes | `features/companywallet/usecases/workers.go:188` | existing |
| 61.8 | `wallet_allocation.cancelled` | yes | `features/companywallet/usecases/allocations.go:501` | existing |
| 61.8 | `wallet_projection.updated` | yes | `features/finance/usecases/ingestion.go:120` | X3 wire rename (ADR-013): stored fleet.finance.projection.updated |
| 61.8 | `wallet_projection.reconciliation_failed` | yes | qualified | X3 payload-qualified name: fleet.finance.projection.reconciled + reconciliationStatus DEAD_LETTER |
| 61.8 | `support_case.created` | yes | `features/engagement/usecases/support_quality.go:42` | existing |
| 61.8 | `support_case.updated` | yes | `features/engagement/usecases/support_quality.go:116` | existing |
| 61.8 | `support_case.resolved` | yes | qualified | X3 payload-qualified name: support_case_projection.updated + status/previousStatus (new field) |
| 61.8 | `support_case.closed` | yes | qualified | X3 payload-qualified name: support_case_projection.updated + status/previousStatus |
| 61.8 | `notification_rule.created` | yes | `features/communications/usecases/rules.go:60` | existing |
| 61.8 | `notification_rule.updated` | yes | `features/communications/usecases/rules.go:52` | existing |
| 61.8 | `notification_rule.disabled` | yes | qualified | X3 payload-qualified name: notification_rule.updated + enabled/previousEnabled (new field) |
| 61.8 | `report_run.requested` | yes | `features/analytics/usecases/service.go:294` | existing |
| 61.8 | `report_run.started` | yes | `features/analytics/usecases/service.go:427` | X3 new emitter |
| 61.8 | `report_run.completed` | yes | `features/analytics/usecases/service.go:455` | X3 wire rename (ADR-013): stored report_run.ready |
| 61.8 | `report_run.failed` | yes | `features/analytics/usecases/service.go:468` | existing |
| 61.8 | `export.requested` | yes | `features/exports/usecases/service.go:160` | X3 new emitter |
| 61.8 | `export.completed` | yes | `features/exports/usecases/worker.go:122` | X3 new emitter |
| 61.8 | `export.expired` | yes | `features/exports/usecases/worker.go:161` | X3 new emitter |
| 61.8 | `import.requested` | yes | `features/bulkimports/usecases/generic.go:187` | X3 wire rename (ADR-013): stored bulk_import.created |
| 61.8 | `import.validated` | yes | `features/bulkimports/usecases/service.go:111` | X3 new emitter |
| 61.8 | `import.committed` | yes | `features/bulkimports/usecases/service.go:113` | X3 new emitter |
| 61.8 | `import.completed` | yes | `features/bulkimports/usecases/service.go:115` | X3 new emitter |
| 61.8 | `import.failed` | yes | `features/bulkimports/usecases/service.go:117` | X3 new emitter |
| 61.8 | `automation_rule.created` | yes | `features/analytics/usecases/automation.go:53` | existing |
| 61.8 | `automation_rule.activated` | yes | `features/analytics/usecases/automation.go:145` | existing |
| 61.8 | `automation_rule.disabled` | yes | `features/analytics/usecases/automation.go:145` | existing |
| 61.8 | `automation_execution.started` | yes | `features/analytics/usecases/automation.go:227` | existing |
| 61.8 | `automation_execution.completed` | yes | dynamic | existing dynamic family: analytics/usecases/automation.go `automation_execution.`+final |
| 61.8 | `automation_execution.failed` | yes | dynamic | existing dynamic family: analytics/usecases/automation.go `automation_execution.`+final |
| 61.8 | `automation_execution.approval_required` | no |  | not produced: no state change in Fleet (ADR-019) |
| 61.8 | `api_client.created` | yes | `features/integrations/usecases/service.go:202` | existing |
| 61.8 | `api_client.rotated` | yes | `features/integrations/usecases/service.go:278` | existing |
| 61.8 | `api_client.revoked` | yes | `features/integrations/usecases/service.go:326` | existing |
| 61.8 | `webhook_subscription.created` | yes | `features/integrations/usecases/service.go:371` | existing |
| 61.8 | `webhook_subscription.updated` | yes | `features/integrations/usecases/service.go:433` | existing |
| 61.8 | `webhook_subscription.disabled` | yes | `features/integrations/usecases/service.go:435` | existing |
| 61.8 | `webhook_delivery.succeeded` | yes | `features/integrations/usecases/worker.go:240` | existing |
| 61.8 | `webhook_delivery.failed` | yes | `features/integrations/usecases/worker.go:283` | existing |
| 61.8 | `webhook_delivery.dead_lettered` | yes | qualified | X3 payload-qualified name: webhook.delivery_failed + status DEAD_LETTERED |
| 61.8 | `webhook_delivery.replayed` | yes | `features/integrations/usecases/service.go:579` | existing |
## Step 2: what changed, by emitter

| Event(s) | Transition | Files | Test |
| --- | --- | --- | --- |
| `branch.activated` / `branch.deactivated` | `UpdateBranch` status ACTIVE<->INACTIVE (next to `branch.updated`) | `organizations/usecases/structure.go` | `TestX3BranchActivatedAndDeactivated`, `TestBranchLifecycleEvent` |
| `approval.approved` / `.rejected` / `.step_completed` | `Decide`; payload gains `decision`, `step`, `stepCompleted` | `approvals/usecases/service.go`, qualified rule | `TestX3ApprovalDecisionsTravelUnderTheirSpecNames`, `TestSection61NameForUsesThePayload` |
| `provider_asset.changed` | asset `Assign` / `UnassignProvider`, on the provider membership aggregate; payload uses `assignmentStatus`, never `status` (so the shared eligibility receiver cannot read it as an asset restriction) | `assets/usecases/service.go`, `lifecycle.go` | `TestX3InspectionStartedAndProviderAssetChanged` |
| `inspection.started` | `CreateInspection` (created IN_PROGRESS), now in a transaction with the event | `inspections/usecases/service.go`, `repositories/repository.go` (`InsertInspection` takes a querier) | same |
| `trip_projection.created/state_changed/location_updated/completed/cancelled` | `IngestTracking`; the event records `change` from the prior projection state (`PriorState` repo read, `models.ProjectionChange`) | `tracking/usecases/service.go`, `models/models.go`, `repositories/repository.go` | `TestX3TripProjectionAndGeofenceSpecNames`, `TestProjectionChange` |
| `geofence.entered/exited/dwell_exceeded` | existing durable `section16.geofence.evaluate` job (point-in-circle/polygon on each tracking position, dwell >= 5 min); stored `geofence.triggered` + `eventRule` | qualified rule only | `TestX3TripProjectionAndGeofenceSpecNames` |
| `invoice.partially_paid` / `invoice.paid` | `ApplyPayment` when the invoice's payment status moves (`SetInvoicePaymentStatus` now returns previous status and version) | `financeops/usecases/invoices.go`, `repositories/repository.go` | `TestX3InvoicePaymentAndCreditEvents` |
| `invoice.credited` | `CreditInvoice` when the credit note clears the balance | `financeops/usecases/invoices.go` | same |
| `expense.paid` | expense posting worker; `MarkExpensePosted` joins the transaction and reports the move | `financeops/usecases/workers.go`, `repositories/expenses.go` | build + financeops suites (no fixture posts expenses end to end; see "not closed") |
| `expense.submitted` / `expense.rejected` / `expense.decided` | BUG FIX: the name was built as `"expense."+command+"d"` = `expense.submitd`, `expense.rejectd`; now `models.ExpenseCommandEvent` | `financeops/models/rules.go`, `usecases/expenses.go` | `TestExpenseCommandEvent` |
| `sla.updated` | BUG FIX: `UpdateSLA` announced `organization.sla.created.v1` for an edit; now `organization.sla.updated.v1` | `crm/usecases/events.go`, `slas.go` | `TestX3CRMSpecNames` |
| `customer.credit_hold_created` / `_lifted` | credit hold apply/release; payload gains `previousBlocking` | `crm/usecases/events.go` | same |
| `lead.qualified` / `lead.lost` | lead status change QUALIFIED / DISQUALIFIED | qualified rule | same |
| `wallet_allocation.submitted` | allocation claimed APPROVED -> SUBMISSION_PENDING before the Wallet call | `companywallet/usecases/workers.go` | `TestUnknownOutcomeIsResolvedByReadBackNotResubmission` (asserts exactly one, and `wallet_allocation.succeeded`) |
| `wallet_allocation.approved`, `wallet_projection.updated`, `wallet_projection.reconciliation_failed` | qualified (decided + APPROVED; reconciled + DEAD_LETTER) and rename | `section61_qualified.go`, `section61.go` | unit |
| `pick_wave.created`, `pick_task.created` | `CreatePickWave` (wave insert, each task insert) | `warehouse/usecases/inbound_outbound.go` | `TestX3WarehouseTaskAndPackingEvents` |
| `putaway_task.created` | receipt COMPLETE creates the put-away tasks | same | same |
| `packing_unit.sealed` | packing unit created with a seal number (status SEALED) | same | same |
| `verification.submitted/processing/approved/rejected/revoked` | Fleet relaying verification-compliance-service: dispatch accepted (SUBMITTED) and `ApplyVerificationOutcome`; payload `subjectType`, `subjectId`, `requirement`, `status`, `remediable` | `organizations/usecases/submission_activation.go`, `verification_outcome.go` | `TestCompanyActivationFromVerificationDecision` (extended), `TestVerificationEventType` |
| `report_run.started` | report generator claims QUEUED -> RUNNING (`ClaimRun` now transactional and reports the move); `ready`/`failed` move to aggregate version 3 | `analytics/usecases/service.go`, `repositories/repository.go` | `TestSection24AnalyticsRecommendationsAutomationAndGovernance` (extended) |
| `export.requested/completed/expired` | export create, generation complete, expiry sweep (`ExpireReady` returns the expired jobs, `FOR UPDATE SKIP LOCKED`); `Options.Events` wired in `BuildExportsService` | `exports/usecases/*.go`, `repositories/repository.go`, `app/exports_wiring.go` | `TestX3ExportLifecycleEvents` |
| `import.requested/validated/committed/completed/failed` | generic and legacy import workers settle outcomes through `settleImport` (outcome + event in one transaction); `CreateGeneric` now announces `import.requested` too | `bulkimports/usecases/*.go` | `TestX3ImportLifecycleEvents` |
| `support_case.resolved/closed` | support projection update; payload gains `previousStatus` | `engagement/usecases/support_quality.go`, `repositories/repository.go` | unit |
| `claim.submitted/approved/rejected/settled/closed` | claim update; payload gains `previousStatus` | `financeops/usecases/expenses.go` | unit |
| `notification_rule.disabled` | rule update with `enabled=false`; payload gains `previousEnabled` (`LockRule` returns it) | `communications/*` | unit |
| `webhook_delivery.dead_lettered` | terminal delivery failure (stored `webhook.delivery_failed`, status DEAD_LETTERED) | qualified rule | unit |
| `work_order.returned_to_service` | return-to-service approval, on the work order (next to `asset.returned_to_service`) | `maintenance/usecases/service.go` | maintenance suites |
| `transport_order.in_execution/completed`, `shipment.picked_up..exception`, `package.loaded/unloaded/delivered`, `stock.moved/adjusted`, `sla.breached` | existing transitions, qualified by status/outcome/movement type | qualified rules | unit |

### Events package

- `internal/events/section61_qualified.go` (new): the rules, `Section61NameFor`, `Section61QualifiedNames`,
  `Section61QualifiedSources`.
- `envelope.go`, `outbox.go`, `redis_publisher.go`: use `Section61NameFor`.
- `section61.go`: 36 `exactRenames` entries (see table).
- `section61_catalogue.go`: 108 names added, 27 stale pre-rename names removed; AsyncAPI regenerated.
- `internal/section61contract`: the literal scanner now also reads raw-string (backtick) literals (it missed
  `training.expired`, which was emitted but not catalogued); new `TestPayloadQualifiedNamesAreCatalogued`.

## Rows not closed

- The 15 "not produced" names and 3 X1 names: ADR-019 (no state change in Fleet; e.g. manifest depart/arrive/reconcile,
  packing stage/load, yard positioning, payroll allocations_requested, restriction/verification expiry).
- `approval.step_completed` is proven by unit test only: the platform default policy is single-step, and building a
  multi-step policy fixture was out of scope; the stored payload carries `stepCompleted` from the same code path the
  integration test drives.
- `expense.paid`: no integration fixture drives the expense posting worker through a confirmed Wallet posting; the
  change is the transactional `MarkExpensePosted` + event, compiled and covered by the existing financeops suites.

## Consumer impact (wire names that changed)

`asset.blocked` -> `asset.restricted`, `provider_membership.removed` -> `.ended`,
`provider_membership.association_accepted` -> `.accepted`, plus the other renames in the table. The shared receiver
`shared/go/fleetevents` maps RESTRICTED and ENDED to the same decisions it applied to BLOCKED and REMOVED, so
Dispatch/Hauling/Taxi restriction projections behave the same (only the reason code for a defect block reads
`ASSET_RESTRICTED` instead of `ASSET_BLOCKED`). Stored names, webhooks and automation triggers are unchanged.

## ADRs

- `services/fleet-partner-service/docs/adr/ADR-019-x3-section61-payload-qualified-names.md`

## Changes outside fleet-partner-service

None.

## Config variables / migrations

None added (no schema change was needed).

## Shared files touched (merge notes for the coordinator)

- `internal/events/section61.go`, `section61_catalogue.go`, `docs/asyncapi/section61-events.asyncapi.json`
  (regenerate the AsyncAPI after merging any other stream's catalogue additions: `go run docs/asyncapi/generate61.go`).
- `internal/section61contract/catalogue_test.go`.
- Overlap with X1: `assets/usecases/service.go` (`Assign`) and `lifecycle.go` (`UnassignProvider`) gain a
  `providerAssetChanged` call; `warehouse/usecases/inbound_outbound.go` `ReceiptCommand` COMPLETE branch gains the
  `putaway_task.created` record (X1 changes the receipt DRAFT/submit branches of the same function).
- Integration tests extended: `company_activation_test.go`, `companywallet_test.go`,
  `analytics_governance_section24_56_test.go`; `generic_imports_test.go` fixture now passes `Events`.

## Tests

PostgreSQL 18 at `127.0.0.1:55432/fleet_test_x3` (migrated with `go run ./cmd/test-migrate`). `-race` is not
available (no C compiler).

- `go build ./...` and `go vet ./...`: clean. `gofmt -l` is clean on every Go file X3 touched (checked on the
  LF-normalized content; files keep their CRLF checkout).
- `go test -p 1 -count=1 ./...`: 106 packages ok, 1 failed (`internal/integration`). That run hit the default 10m
  `go test` timeout for the integration package, and `TestExpiredDecisionDoesNotAuthorize` failed once under load. Run
  alone it passes, and it passed in the rerun.
- Integration package rerun with `-timeout 120m`: every test passed except `TestAuthStartRejectsPasswordAndMissingFields`,
  which failed with `connect test database: context deadline exceeded`. That is a connection timeout in test setup. The
  test passes when run alone. Neither test touches code X3 changed.
- New and extended tests, all passing: `TestX3BranchActivatedAndDeactivated`,
  `TestX3ApprovalDecisionsTravelUnderTheirSpecNames`, `TestX3ExportLifecycleEvents`, `TestX3ImportLifecycleEvents`,
  `TestX3InvoicePaymentAndCreditEvents`, `TestX3TripProjectionAndGeofenceSpecNames`,
  `TestX3WarehouseTaskAndPackingEvents`, `TestX3InspectionStartedAndProviderAssetChanged`, `TestX3CRMSpecNames`. Extended:
  `TestCompanyActivationFromVerificationDecision`, `TestUnknownOutcomeIsResolvedByReadBackNotResubmission` and
  `TestSection24AnalyticsRecommendationsAutomationAndGovernance`. Unit tests: `TestSection61NameForUsesThePayload`,
  `TestWireUsesTheQualifiedName`, `TestPayloadQualifiedNamesAreCatalogued`, `TestBranchLifecycleEvent`,
  `TestVerificationEventType`, `TestExpenseCommandEvent` and `TestProjectionChange`.
- Note for whoever runs the full suite: the integration package needs `-timeout` well above 10m.
