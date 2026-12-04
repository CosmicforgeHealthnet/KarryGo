# Runbook: mass notification failure

Fleet records notification intents and hands them to notification-service; it never sends
email/push itself.

## Signals

- `FleetNotificationFailures`: `fleet_partner_notification_intents{status=~"FAILED|DEAD_LETTERED|OUTCOME_UNKNOWN"}` > 50.
- Downstream: `fleet_partner_circuit_breaker_state{dependency="notification-service"}`,
  `fleet_partner_client_calls_total{service="notification-service"}` by outcome,
  `GET /internal/fleet-partner/v1/status/dependencies` (`lastErrorClass`, `lastSuccessAt`).
- `/readyz` degraded with `dependency:notification-service`.
- CRM notification operations: `GET /fleet-partner/v1/crm/notification-operations`.
- Authentication email delivery is separate: see `auth-delivery-failure.md`.

## Diagnose

1. Unconfigured or wrong credentials: dependency status `configured:false`, or calls failing with
   `unauthenticated` - check `FLEET_PARTNER_NOTIFICATION_SERVICE_BASE_URL` /
   `FLEET_PARTNER_NOTIFICATION_SERVICE_SECRET` and notification-service's caller allowlist.
2. notification-service outage: circuit OPEN; follow that service's runbook.
3. Template / payload rejection: failures are `validation`; fix the template, do not retry.

## Recover

- Intents in `OUTCOME_UNKNOWN` are resolved with the original idempotency key; never create new
  intents for the same event (recipients would be messaged twice).
- After the cause is fixed replay: `POST /fleet-partner/v1/crm/notification-operations/:operationId/replay`,
  `POST /fleet-partner/v1/alerts/jobs/:jobId/replay`, or job retries (`worker-dead-letter-growth.md`).
- Contain a runaway rule by narrowing it: `PUT /fleet-partner/v1/notification-rules`.

## Verify

The failing intent count falls; `lastSuccessAt` for notification-service is recent.
