# Runbook: downstream dependency circuit open

## Signals

- `FleetDependencyCircuitOpen`: `fleet_partner_circuit_breaker_state{dependency}` = 2 (OPEN).
- `GET /readyz` -> 200 `degraded` with `dependency:<service>` unavailable (non-critical: the core
  API keeps serving).
- `GET /internal/fleet-partner/v1/status/dependencies` (HMAC) shows `configured`,
  `circuitState`, `lastErrorClass`, `lastErrorAt`, `lastSuccessAt` per service.

## What it means

A circuit opens after `FLEET_PARTNER_CIRCUIT_BREAKER_FAILURE_THRESHOLD` transient/permanent/
unknown failures within `FLEET_PARTNER_CIRCUIT_BREAKER_OBSERVATION_WINDOW`; while open, calls are
refused locally for `FLEET_PARTNER_CIRCUIT_BREAKER_OPEN_DURATION`, then probed. Validation,
auth, not-found and conflict answers never count.

## Route by dependency

| Dependency | Runbook |
| --- | --- |
| payment-wallet-service | `wallet-discrepancy.md` |
| notification-service | `mass-notification-failure.md` |
| media-file-service | `object-storage-media-outage.md` |
| driver-dispatch-delivery-service, driver-hauling-service, driver-taxi-service | `source-execution-unknown.md` |
| others | check the owning service's health; Fleet recovers automatically when it does |

`lastErrorClass` `unauthenticated` or `forbidden` with a configured client means a credential or
allowlist problem, not an outage - fix configuration rather than waiting.
