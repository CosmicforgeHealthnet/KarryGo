# ADR-015 (W3): Provider availability is derived on read, not stored in provider_availability_projections

- Status: PROPOSED (work stream W3, 2026-12-04); AMENDED by X4 (2026-12-04): the projection table now exists
- Affected specification: Sections 39.3, 57.2 (provider_availability_projections), 60, 61.2

## Context

Spec 57.2 lists a `provider_availability_projections` table (membership_id
primary key, availability_state, location, last_event_id, source_version)
fed by `provider.availability.changed` events from the provider services.

Today Fleet answers `GET /providers/{id}/availability`
(`internal/features/providers/usecases/availability.go`) by recomputing it
on every request from the records that decide it: membership status,
approved leave, shift assignment, mandatory qualification expiry, live
company work (marketplace and private assignments) and the latest tracking
projection. Every input is returned beside the answer.

The 2026-12-03 re-audit (`02-events-workers.md`, row 60-2) found that no
provider service produces `provider.availability.changed` yet, and no
signed ingest endpoint exists for it (row 60-1, owned by W7/W8).

## Decision

Fleet keeps availability as an on-read derivation and does not add
`provider_availability_projections` now.

1. The only data a projection table would add is the provider's own
   online/offline state and location as reported by the provider service.
   With no producer, a table would never be written by a real flow, which
   the work-stream rules forbid.
2. Every fact Fleet owns is already authoritative in its own table.
   Copying them into a second row creates a cache that can disagree with
   its sources (a leave approved but the row not refreshed), which is the
   failure the derivation exists to avoid.
3. Location already has a projection: `fleet_partner_tracking_projections`,
   with its own freshness rules, used by the derivation.

## Consequences

- No availability row can be stale relative to Fleet's own records.
- A list of many providers' availability costs one derivation per provider;
  acceptable at current scale (the endpoint is per provider).
- When a provider service starts producing `provider.availability.changed`
  (W8) and the signed ingest exists (W7), the table is added then: the
  consumer upserts `provider_availability_projections` (membership_id,
  availability_state, location, last_event_id, source_version, guarded by
  source_version) and the derivation reads it as one more input, so the
  provider's own state joins the existing reasons without replacing them.

## Amendment (X4, 2026-12-04): producers exist, the table is added

The condition above is now met. `driver-dispatch-delivery-service`,
`driver-taxi-service` and `driver-hauling-service` emit
`provider.availability.changed` for providers linked to a Fleet organization
(shared `fleetevents.PlatformOutbox`, transactional outbox + signed relay to
`POST /internal/fleet-partner/v1/platform-events`, each behind a default-off
flag), with states normalized to ONLINE / OFFLINE / UNAVAILABLE and source
versions contiguous per (organization, subject).

- Migration `000143` adds `fleet_partner_provider_availability_projections`
  (membership_id primary key, organization, provider service/id,
  availability_state, reason_code, location (reserved, not yet reported),
  last_event_id, source_version, reported_at). The ingest upserts it in the
  same transaction as the inbox row and the synchronization projection, only
  when the incoming source version is higher.
- The ingest resolves the subject against Fleet's own live memberships. An
  event for a provider Fleet does not manage (unknown provider, unknown
  organization, membership of another service) is accepted (202,
  `ignored: true`) and recorded in the inbox, never rejected or retried, so a
  producer cannot loop on it.
- `GET /providers/{id}/availability` keeps the on-read derivation and reads
  the row as one more input (`inputs.providerState`): OFFLINE adds the
  BLOCKING reason `PROVIDER_OFFLINE`, UNAVAILABLE adds `PROVIDER_UNAVAILABLE`,
  ONLINE adds nothing. With no row (no producer enabled, or the provider never
  reported) the answer is exactly the previous derivation, so this is the
  fallback the amendment requires.
- The derivation's own facts (membership, leave, shift, qualifications, work,
  tracking) are still read from their source tables; the projection never
  copies them.
