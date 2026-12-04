# ADR-007 (W7): Section 61 names on the wire, legacy names in storage; command envelope in headers

- Status: PROPOSED (W7, 2026-12-04)
- Affected specification: Sections 60.9, 60.10, 61, 62
- Builds on: ADR-005 (signed HTTP event transport with Section 61 names)

## Context

ADR-005 renames Fleet's events to Section 61 names. Fleet stores 450+ domain
event names (for example `organization.orders.order.confirmed.v1`) and three
things already key on those stored names: organization automation rules
(customer-authored trigger types), organization webhook subscriptions (the
public integration catalogue) and analytics/report queries over the outbox.

Section 60.10 asks for a command envelope (commandId, idempotencyKey,
schemaVersion, issuedAt, expiresAt, requestId, correlationId, actor,
organizationId, resourceVersion) on internal write calls. Several receivers
decode request bodies with unknown fields refused.

## Decision

1. The outbox keeps the stored domain name in `event_type` and the stored
   envelope shape (flat aggregate, `payload`) plus the new Section 61 fields
   (actor, requestId, causationId, traceparent, metadata). A computed
   `section61_event_type` column holds the Section 61 name.
2. Everything that leaves Fleet (signed HTTP delivery, the Redis stream's new
   `section61_envelope` field) carries the Section 61 wire envelope: nested
   aggregate, `data`, and the Section 61 name without `.vN`
   (`events.Section61Name`: strip the suffix, rename the domain prefixes
   listed in `internal/events/section61.go`). New events are published with
   their Section 61 name plus `.v1`, so storage and wire stay consistent.
3. Readers inside Fleet accept both shapes (`Envelope.UnmarshalJSON`); a wire
   event without a suffix maps back onto its registered `.vN` name.
4. The Section 60.10 command envelope travels as request headers
   (`X-Command-Id`, `X-Command-Schema-Version`, `X-Command-Issued-At`,
   `X-Command-Expires-At`, `X-Actor-Type`, `X-Actor-Id`,
   `X-Resource-Version`, with the existing `Idempotency-Key`,
   `X-Request-ID`, `X-Correlation-ID`, `X-Causation-ID`,
   `X-Organization-ID`). Bodies are unchanged. The HMAC signature does not
   cover these headers; they are metadata, not authorization.

## Consequences

- Automation rules, webhooks and analytics keep working unchanged.
- Consumers see only Section 61 names. `docs/asyncapi/section61-events.asyncapi.json`
  is the catalogue and `internal/section61contract` fails when the source
  emits a name that is not catalogued.
- Receivers that want to enforce `expiresAt` or `resourceVersion` read the
  headers; a later step may move them into a signed envelope once every
  receiver accepts it.
- The fuel-anomaly "quantity vs capacity" rule compares a fuel quantity with
  the asset's `capacity` only when that capacity is recorded in a fuel unit
  (litres, kWh, gallons) matching the fuel record's unit. Assets have no
  separate tank-capacity field; cargo capacity (tonnes, pallets) is never
  compared with fuel.
