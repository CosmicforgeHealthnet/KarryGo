# Runbook: source execution outcome unknown

A command sent to an execution authority (driver-dispatch-delivery-service,
driver-hauling-service, driver-taxi-service) timed out or failed ambiguously. Fleet does not
know whether the trip/delivery was created. **Never assume failure and never resend a new
command**: an ambiguous create resolved by guessing is how a second vehicle is dispatched.

## Signals

- `FleetSourceUnknownOutcomes`: `fleet_partner_source_unknown_outcomes_total`.
- `fleet_partner_source_command_errors_total`, `fleet_partner_source_command_duration_seconds_bucket`.
- Circuit state for the authority: `fleet_partner_circuit_breaker_state{dependency=...}` and
  `GET /internal/fleet-partner/v1/status/dependencies` (`lastErrorClass` `unknown_outcome`,
  `transient`, `circuit_open`).
- Accepted assignments stuck before execution: `fleet_partner_assignment_execution_reconciliation_total`.

## Resolve by read-back

1. Wait for the authority to be reachable (`circuitState` CLOSED / HALF_OPEN).
2. Execution-start operations retry with the SAME idempotency key (`exec-<assignmentId>`), so the
   worker's own retry (`FLEET_DISPATCH_EXECUTION_START_ENABLED`, `FLEET_EXECUTION_START_*`)
   resolves most cases by read-back without intervention.
3. Private executions: `POST /fleet-partner/v1/private-executions/:executionId/replay` and
   reconciliation cases `POST /fleet-partner/v1/private-execution-reconciliations/:caseId/replay`.
4. Marketplace reconciliation runs on the worker (trip -> assignment sync); confirm
   `fleet_partner_marketplace_trip_assignment_sync_total` advances.

## Stop the bleeding

If an authority is returning ambiguous answers at volume, disable its integration
(`FLEET_HAULING_INTEGRATION_ENABLED=false`, `FLEET_TAXI_INTEGRATION_ENABLED=false`,
`FLEET_DISPATCH_EXECUTION_START_ENABLED=false`, or the global `FLEET_INTEGRATIONS_KILL_SWITCH`).
Acceptances stay durable; execution starts queue and resume when re-enabled.
