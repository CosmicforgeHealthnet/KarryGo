# Fleet event consumer contract (W7 -> W8)

Status: FROZEN for Sections 34-72 (W7 publishes, W8 implements receivers).
Decision record: `services/fleet-partner-service/docs/adr/ADR-005-event-transport.md`.
Catalogue and JSON schema: `services/fleet-partner-service/docs/asyncapi/section61-events.asyncapi.json`.

Fleet (`fleet-partner-service`) delivers every event from its transactional outbox to each
subscribed consumer service over HMAC-signed HTTP. A consumer is configured in Fleet with a base
URL, an event-type allowlist and a shared secret; each consumer has its own cursor, so a slow or
failing consumer never blocks the others.

## Request

```
POST {consumer base origin}/internal/fleet-events/v1/events
Content-Type: application/json
X-Service-Name: fleet-partner-service
X-Service-Timestamp: <unix seconds>
X-Service-Nonce: <random hex, unique per request>
X-Service-Signature-Version: 2
X-Service-Signature: <hex HMAC-SHA256, see below>
X-Fleet-Event-Id: <eventId>               (informational, equals body.eventId)
X-Fleet-Event-Type: <eventType>           (informational, equals body.eventType)
X-Fleet-Delivery-Attempt: <1-based attempt number>  (informational)
traceparent: <W3C traceparent, when the event carries one>
```

- The path is mounted at the ROOT of the receiving service (not under its `/api/v1/...` base).
  Fleet's configured consumer URL is a bare origin, e.g. `http://localhost:8105`; Fleet appends
  `/internal/fleet-events/v1/events`.
- Signature: produced by `shared/go/serviceauth.SignRequest(req, "fleet-partner-service", secret, body, now)`.
  Canonical string = `"2\nfleet-partner-service\nPOST\n/internal/fleet-events/v1/events\n<timestamp>\n<nonce>\n<hex sha256(body)>"`,
  HMAC-SHA256 with the shared secret, hex encoded.
- Verification on the receiver: `serviceauth.Middleware(serviceauth.NewVerifier(secrets, 5*time.Minute))`
  where `secrets` contains `fleet-partner-service=<secret>` (env convention `<SERVICE>_SERVICE_SECRETS`).
  Receivers SHOULD additionally refuse callers other than `fleet-partner-service` on this route and
  SHOULD keep a nonce replay guard if they already have one.
- One event per request. The body is exactly the Section 61 envelope below (no wrapper).

## Body: Section 61 envelope

```json
{
  "eventId": "evt_01J...",
  "eventType": "organization.activated",
  "schemaVersion": 1,
  "occurredAt": "2026-12-03T10:15:30.123Z",
  "producer": "fleet-partner-service",
  "aggregate": { "type": "organization", "id": "org_01J...", "version": 7 },
  "organizationId": "org_01J...",
  "actor": { "type": "staff", "id": "stf_01J..." },
  "requestId": "req-...",
  "correlationId": "corr-...",
  "causationId": "evt_01J... or command id",
  "traceparent": "00-<32 hex>-<16 hex>-01",
  "data": { },
  "metadata": {
    "classification": "internal",
    "retentionClass": "operational",
    "backfill": false
  }
}
```

| Field | Type | Required | Notes |
|---|---|---|---|
| eventId | string | yes | Globally unique. The idempotency key for the receiver. |
| eventType | string | yes | Section 61 name, dot separated, WITHOUT a `.v1` suffix. |
| schemaVersion | integer >= 1 | yes | Version of `data` for this eventType. |
| occurredAt | RFC 3339 UTC | yes | When the state change committed in Fleet. |
| producer | string | yes | Always `fleet-partner-service`. |
| aggregate.type / .id / .version | string / string / integer | yes | Version increases per aggregate; deliveries to one consumer are ordered by (aggregate, version). |
| organizationId | string | no | Absent only for platform-scoped events. |
| actor.type | string | yes | `staff`, `provider`, `service`, `system`, `customer`, `operator`. |
| actor.id | string | no | Empty for `system`. |
| requestId | string | no | Originating HTTP request id, when there was one. |
| correlationId | string | yes | Stable across a business flow. |
| causationId | string | no | eventId or commandId that caused this event. |
| traceparent | string | no | W3C trace context. |
| data | object | yes | Event-specific payload (schema per eventType in the AsyncAPI file). |
| metadata.classification | string | yes | `public`, `internal`, `confidential`, `restricted`. |
| metadata.retentionClass | string | yes | `operational`, `financial`, `audit`, `personal`. |
| metadata.backfill | boolean | yes | `true` when the delivery is an operator replay / backfill; receivers should apply it but MUST NOT re-trigger customer-facing side effects (notifications) for backfilled events. |

Receivers MUST ignore unknown top-level and metadata fields (forward compatibility).

## Response semantics

| Receiver response | Fleet behaviour |
|---|---|
| 200 or 202 (any body) | Accepted. Also the required answer for a DUPLICATE eventId already processed (idempotent by eventId). |
| 204 | Treated as accepted. |
| 4xx except 408, 425, 429 | Permanent rejection: the delivery is dead-lettered for that consumer only (operator replay possible). |
| 408, 425, 429, 5xx, timeout, connection error | Retried with capped exponential backoff (2^n s, max 300 s) up to the configured attempts, then dead-lettered. |

Receivers should reply with the platform success envelope `{ "success": true, "data": { "accepted": true, "duplicate": false } }`
but Fleet only inspects the status code.

## Ordering and delivery guarantees

- At-least-once. Duplicates are possible (retry after timeout, operator replay); dedupe on eventId.
- Per consumer, events of the same aggregate (type + id) are delivered in aggregate-version order:
  Fleet does not deliver version N+1 to a consumer until version N was accepted or dead-lettered for it.
- Different aggregates are delivered independently; there is no global order.
- A consumer only receives event types in its configured allowlist.

## Fleet configuration (for operators)

```
FLEET_EVENT_DELIVERY_ENABLED=true
FLEET_EVENT_CONSUMERS=payment-wallet-service|http://localhost:8105|wallet_allocation.*,provider_membership.*;notification-service|http://localhost:8106|*
FLEET_EVENT_CONSUMER_SECRETS=payment-wallet-service=<secret>,notification-service=<secret>
```

The secret for consumer X is the value X lists for `fleet-partner-service` in its own service-secrets variable.
