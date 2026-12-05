# Verification & Compliance Service

## Section 7 contract correction

Vendor verification uses exactly `NOT_STARTED`, `IN_PROGRESS`, `PENDING_REVIEW`, `VERIFIED`, `REJECTED`, `EXPIRED`, `SUSPENDED`; plain `PENDING` is rejected as a Vendor case status. Outbox `delivery_status=PENDING` is an unrelated worker state. Signed Vendor callbacks target the direct-service root route `POST /internal/vendor/v1/verification-events`, not the accidental `/api/v1/vendor/internal/vendor/v1/verification-events` composition.

Owns formal verification decisions, source versions, decision history, and
compliance review workflows. Vendor Service consumes projections; it cannot
approve or set a verification result.

## Vendor verification cases (Section 7)

The additive Vendor contract is mounted at
`/api/v1/verification-compliance/internal/vendor-cases` and requires HMAC v2,
an allowlisted service identity, and a database-claimed single-use nonce.

| Method | Path | Caller | Purpose |
| --- | --- | --- | --- |
| `POST` | `/cases` | `vendor-service` | Idempotently create a case in `PENDING_REVIEW` |
| `GET` | `/cases/by-client-reference/:clientReference` | Vendor/Admin | Authoritative unknown-outcome read-back |
| `GET` | `/cases/:caseRef` | Vendor/Admin | Read by opaque authority reference |
| `POST` | `/cases/:caseRef/decisions` | `admin-backoffice-service` only | Version-guarded formal decision |

Dimensions are exactly `IDENTITY`, `BUSINESS`, `BANK`, `LOCATION`, `BRAND`,
and `FOOD_KITCHEN`. Statuses are exactly `NOT_STARTED`, `IN_PROGRESS`,
`PENDING_REVIEW`, `VERIFIED`, `REJECTED`, `EXPIRED`, and `SUSPENDED`.
Vendor case and history tables are migration `000002_vendor_verification_cases`.

Decisions append `vendor.verification.status_changed` to the transactional
outbox. When `VERIFICATION_COMPLIANCE_VENDOR_CALLBACK_URL` and
`VERIFICATION_COMPLIANCE_VENDOR_CALLBACK_SECRET` are configured together, a
leased worker signs the callback as `verification-compliance-service`, retries
with bounded exponential backoff, dead-letters after eight attempts, and
supports operator replay in code. Vendor independently polls by client
reference until a terminal result, so either delivery path repairs the other.
The machine-readable contract is `docs/openapi/vendor-cases.openapi.json`.


## Secure Admin (Section 18)

Verification is the sole authority for a vendor case's formal status. Automation
assists; a named reviewer decides; HQ and Vendor observe.

**One state machine.** `internal/features/vendors/casestate.go` is the only
definition of legal moves, used by the signed decision route, the Secure Admin
command executor and the expiry sweep:
`NOT_STARTED→IN_PROGRESS|PENDING_REVIEW`, `PENDING_REVIEW→IN_PROGRESS|VERIFIED|REJECTED`,
`IN_PROGRESS→PENDING_REVIEW|VERIFIED|REJECTED`, `VERIFIED→SUSPENDED|EXPIRED`,
`REJECTED|EXPIRED|SUSPENDED→PENDING_REVIEW` only with an appeal reference.
`VERIFIED` needs a future `expires_at`; `REJECTED`/`SUSPENDED` need an upper-case
token `reason_code`. Every decision (`vendors.ApplyDecision`) locks the case,
fences on `source_version`, writes the append-only history naming the decider
(`decided_by` + `decided_by_kind` STAFF/SERVICE/SYSTEM), records the appeal on a
reopen and queues the existing signed Vendor callback (`verification_outbox`,
retry, dead letter, `Replay`), all in one transaction.

The decision route now returns `404 CASE_NOT_FOUND`, `409 ILLEGAL_TRANSITION`,
`409 VERSION_CONFLICT`, `409 IDEMPOTENCY_CONFLICT` (same key, different case or
body) and `400` validation codes. It accepts optional `appeal_ref` and
`decided_by_staff_ref`. `cmd/vendor-review approve` now requires an expiry date.

**Automated pre-verification** (`VERIFICATION_COMPLIANCE_AUTOMATION_ENABLED`,
default off). A leased, bounded worker evaluates each open case version once and
records immutable findings (`vendor_case_automation_findings`) plus an advisory
`automation_recommendation`. It never changes status or version.

| Check | Meaning |
| --- | --- |
| `DOCUMENT_REFS_PRESENT`, `DOCUMENT_REF_FORMAT` | shape only |
| `DUPLICATE_DOCUMENT_ACROSS_BUSINESSES` | same document cited for another business: dual-source mismatch, `FAIL`/`BLOCKING` |
| `MEDIA_OBJECT_STATE` | missing/revoked/inactive/expired Media object `FAIL`; Media not configured or unreachable `NOT_EVALUATED` |
| `EXTERNAL_AUTHORITY` | no registry/KYC provider is contracted; `DisabledAuthority` is the only implementation, so `SOURCE_UNVERIFIED` |
| `ADDRESS_CONSISTENCY` | always `NOT_EVALUATED`: Verification holds no address data for vendor cases |

Recommendation: any `FAIL` → `REVIEW_REQUIRED`; otherwise external unavailable →
`SOURCE_UNVERIFIED`. `AUTO_ELIGIBLE` would need an external `VERIFIED` and is
unreachable in this build. `VERIFICATION_COMPLIANCE_EXTERNAL_AUTHORITY` accepts
only empty or `disabled`; config refuses anything else.

**Expiry sweep** (`VERIFICATION_COMPLIANCE_CASE_EXPIRY_ENABLED`, default off):
`VERIFIED` cases past `expires_at` become `EXPIRED` (decider `system:expiry`,
reason `COMPLIANCE_LAPSE`) with the normal Vendor callback, so an expired
`FOOD_KITCHEN` compliance stops counting in Vendor.

**Owner boundary** (prefix `VERIFICATION_COMPLIANCE`, everything default off):
`_ADMIN_RESOURCE_READ_ENABLED` / `_ADMIN_CONTEXT_PUBLISH_ENABLED` serve
`/internal/verification/v1/admin/resources/{vendor-cases,vendor-case-findings,asset-capability-cases,organization-submissions}`
(document references, subject text, remediation text and identity data are never
projected; findings are codes only). `_ADMIN_COMMAND_WRITES_ENABLED` /
`_ADMIN_COMMAND_READBACK_ENABLED` serve `/internal/verification/v1/admin/commands`
for `START_REVIEW`, `REQUEST_REMEDIATION` (native grant `verification.case.review`)
and `APPROVE_CASE`, `REJECT_CASE`, `SUSPEND_CASE`, `REOPEN_CASE` (grant
`verification.case.decide`, independent approval required). Read kinds need the
native grants `verification.vendor_cases.read`, `verification.findings.read`,
`verification.asset_cases.read`, `verification.organization_submissions.read` in
`verification_admin_staff_grants`. Nothing is seeded: no grant, policy, key or
approval.

**Admin events.** A trigger appends `verification.vendor_case.changed.v1`
(entity `vendor_verification_case`, version = `source_version`, `business_ref` =
`business_id` only when it is an opaque token) to `admin_event_outbox` in the
same transaction as every case insert or exported-field update; the relay runs
when `VERIFICATION_COMPLIANCE_ADMIN_EVENTS_ENABLED=true` (with
`_ADMIN_EVENTS_BRIDGE_ORIGIN` and `_ADMIN_EVENTS_SECRET_FILE`). Automation-only
recommendation changes are emitted without a version bump (formal versions are
reserved for decisions so automation can never invalidate a reviewer's fenced
command); the Bridge picks them up at the next version or from the snapshot.
Backfill: `GET /internal/verification/v1/admin-events/snapshot?cursor=&limit=`
(≤200), HMAC v2 from `admin-backoffice-service` only, durable nonce, flag
`VERIFICATION_COMPLIANCE_ADMIN_EVENTS_SNAPSHOT_ENABLED` and dedicated secret file
`VERIFICATION_COMPLIANCE_ADMIN_EVENTS_SNAPSHOT_SECRET_FILE`.

Tests: real-PostgreSQL suites serialize on one advisory lock (`internal/testdb`),
so `go test ./...` is safe with `VERIFICATION_COMPLIANCE_TEST_DATABASE_URL` set.


### Scoped admin event export

Migration `000005_admin_event_authorization_scope` selects an unambiguous current
owner allocation for each vendor case. It does not assign business ownership,
seed grants, alter cases, or rewrite historical outbox payloads. SQL only selects
a candidate: the event relay and snapshot handler recheck the Ed25519 signature,
current context revision, revocation, expiry, source binding, exact scope and the
signed `hq_event_sync` purpose of `verification.vendor_cases.read` before export.

Both export paths remain off by default. Enabling either requires the existing
owner policy and owner-context authority configuration. A snapshot key must be
different from configured owner reader, context publisher, command and relay
keys. Snapshots validate all returned events in one read-only repeatable-read
transaction; a missing or revoked allocation rejects the page rather than
claiming complete coverage. Previously queued unscoped events remain unchanged
and are denied by the relay guard; recover through the approved backfill/replay
workflow instead of editing stored event identities or payloads.

Before staging activation, verify the forward migration and source allocations,
install a signed source policy including the feed purpose, use separate private
credentials, and complete the Bridge/HQ acceptance checks. A passing disposable
suite is not evidence that the source has been activated or that staff have
received data-access permissions.

## C6: one HQ verification inbox (provider and vehicle intake)

Every verification request reaches this service and carries its origin:
`product` (always `karryam`), `source_service`, `subject_type` (COMPANY,
VENDOR, VENDOR_BRANCH, BRAND, DISPATCH_RIDER, TAXI_DRIVER, TRUCK_PROVIDER,
VEHICLE), `subject_id` and an optional `organization_id`. Migration 000008
labels the existing vendor, company and asset-capability families (existing
rows are labelled by the same statement) and adds `provider_verification_cases`
for riders, drivers, truck providers and their vehicles.

- **Intake** `POST /api/v1/verification-compliance/internal/provider-cases/cases`
  (HMAC, caller allowlist `VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_CALLERS`,
  single-use nonce). Contract `verification.provider-intake.v1`
  (`shared/go/verificationintake`). The authenticated caller is the only
  possible origin and may only submit its own subject types. Idempotent per
  source + subject + submission (same key, different content = 409). A newer
  submission supersedes an open case. Documents are references only (media
  object ids or storage URLs). `GET .../cases/:caseRef` lets a source reconcile
  its own case.
- **Decisions** come from HQ through the admin bridge on the
  `verification.admin-command.v1` dictionary: `APPROVE` and `SUSPEND` (both
  need an independent HQ approval), `REJECT` and `REQUEST_MORE_INFO` (reason
  required), on every case family (`vendor-cases`, `organization-submissions`,
  `provider-cases`). The generic actions map onto each family's own transition;
  the older family-specific actions still work.
- **Callbacks**: each provider decision is queued in the deciding transaction
  (`verification_outbox`, `provider.verification.decided.v1`) and delivered
  signed to the source's decision ingress (`verification.provider-decision.v1`)
  over the per-authority `VERIFICATION_COMPLIANCE_{TAXI,DISPATCH,HAULING}_CALLBACK_URL/SECRET`
  pairs, with backoff and dead-lettering. Sources deduplicate by event id and
  ignore decisions older than the one already applied.
- **Bridge reads**: `provider-cases`, `provider-case-documents` (kind, content
  type and media object id; never URLs), `provider-case-history`,
  `verification-cases` (the single cross-family index) and
  `verification-outcomes` (every recorded decision).

Flags: `VERIFICATION_COMPLIANCE_PROVIDER_INTAKE_ENABLED` (needs
`VERIFICATION_COMPLIANCE_PRIVATE_API_ENABLED`), and on the sources
`{DISPATCH,TAXI,HAULING}_VERIFICATION_INTAKE_ENABLED/_URL/_SECRET`. Once a
source's intake is configured HQ is the decider and its local decision route is
off unless `DISPATCH_VERIFICATION_LOCAL_REVIEW_ENABLED`,
`TAXI_PROVIDER_LOCAL_APPROVAL_ENABLED` or `HAULING_PROVIDER_LOCAL_APPROVAL_ENABLED`
is set true.
