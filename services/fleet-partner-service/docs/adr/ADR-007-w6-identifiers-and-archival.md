# ADR-007 (W6): Prefixed opaque text identifiers and selective archived_at

- Status: PROPOSED (W6, 2026-12-03) - records an existing deliberate deviation
- Affected specification: Sections 36 (identifiers), 57.0 (schema conventions)

## Context

Section 36/57.0 prefer UUIDv7 primary keys (`uuid` columns) and an `archived_at`
column on every archivable entity. Fleet has used, since migration 000001, opaque
domain-prefixed identifiers in `text` columns (`internal/platform/ids`): `org_`,
`brn_`, `job_`, `evt_` ... followed by 32 lower-case hex characters from a random
(v4) UUID, validated by `^[a-z]{2,8}_[0-9a-f]{32}$`. 347 tables across 106+
migrations, every repository, every event payload, the OpenAPI specs, the web
app and the dispatch/taxi/hauling/wallet integrations carry these strings.
`archived_at` exists on 12 tables (organizations, CRM, catalogue, assets, warehouse,
documents, scheduled tasks, approval structure ...); other aggregates express
archival as a lifecycle status (`ARCHIVED`, `RETIRED`, `CLOSED`) recorded in their
append-only history table.

## Decision

Keep prefixed text identifiers and keep archival as either `archived_at` or a
lifecycle status with history, whichever the aggregate already uses. New tables
follow the same convention (`ids.New(prefix)`, `text` primary key). External
service IDs remain opaque strings (no format assumption, no cross-service FK).

## Rationale

- The prefix makes every identifier self-describing in logs, support tickets and
  audit exports and lets `ids.Validate` reject an ID of the wrong resource type at
  the edge (a cheap defence against IDOR-by-type-confusion).
- Rewriting 347 tables and every contract to `uuid` is a coordinated breaking change
  across six services with no functional gain; the spec's goals for identifiers
  (non-sequential, non-guessable, no cross-service coupling) are met.
- UUIDv7's benefit is index locality on insert. Fleet's hot tables are read by
  `organization_id` plus a time or status column, so the random key's locality cost
  is small at the expected volume; it can be revisited per table with a generated
  ordering column if profiling shows otherwise.
- A lifecycle status with history carries who/why/when, which a bare `archived_at`
  timestamp does not.

## Consequences

- Section 57.0 "uuid + archived_at everywhere" is not met literally; reviewers check
  instead that IDs come from `ids.New` and that archival is a guarded transition.
- Rollback: not applicable (no change).
