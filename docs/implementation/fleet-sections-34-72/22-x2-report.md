# X2 report: field encryption, audit capture, tax periods, dead-letter register

Branch `fleet-close-x2`, base `3c966170` (staging). All four items are closed.

## Commits

| Commit | Scope |
|---|---|
| `a9cfa9b4` | 64.6 `AuditCapturePolicy=NONE` suppresses audit network metadata |
| `4f5592a8` | 57.7 feature terminal failures mirrored into the dead-letter register (migration 000142) |
| `53639111` | 64.5 real tax-period record, close route, posting guards, retention (migration 000143) |
| `42e46f8b` | 64.4 sealed personal contact and location columns with blind indexes and in-service backfill (migration 000144); ADR-014 update; this report |

## Rows closed

| Gap | Main files | Tests |
|---|---|---|
| 64.6 capture policy | `internal/platform/audit/audit.go` (`captureNetworkMetadata`) | `TestX2AuditCapturePolicyNoneSuppressesNetworkMetadata` |
| 57.7 feature dead letters | `migrations/000142_x2_feature_dead_letters.*`, `internal/platform/deadletters/deadletters.go`, `backgroundops/http/internal.go`, section 27 OpenAPI | `TestX2FeatureDeadLettersJoinTheRegister`, `TestW3DeadLetterRegister` (unchanged, passes) |
| 64.5 tax periods | `migrations/000143_x2_tax_periods.*`, `financeops/{models,repositories,usecases,http}/tax_periods.go`, `financeops/usecases/invoices.go`, `platform/retentionexec/obligations.go`, `stepup`, `riskregistry`, section 22 OpenAPI, Section 61 catalogue + AsyncAPI | `TestX2TaxPeriodsAreRealRecords`, `TestTaxPeriodBoundsUseTheOrganizationTimezone`, `TestW5RetentionEventsObligationsAndDeparture` (passes) |
| 64.4 field encryption | `internal/platform/sealedcolumns`, `fieldcrypto/{sealed_text,coordinates,backfill}.go`, `app/x2_fieldcrypto_backfill.go`, `migrations/000144_x2_sealed_contact_location.*`, repositories in auth, staff, providers, crm, organizations, tracking, proof, governance; `section28contract/sensitivecolumns.go`, `docs/section28-sensitive-column-inventory.json`, ADR-014 "Update (X2)" | `TestX2SealedContactAndLocationColumns`, `fieldcrypto` unit tests (`TestBlindIndexIsKeyedDeterministicAndKindSeparated`, `TestSealTextRoundTripsAndKeepsLegacyAndEmpty`, `TestCoordinatesSealAsOnePair`), section 28 inventory contract |

### 64.6 AuditCapturePolicy=NONE

The audit recorder now reads `fleet_partner_security_settings.audit_capture_policy`
for the entry's organization, in the same transaction, whenever an entry carries
any network evidence. Under `NONE` it drops `ip_hash`, `ua_hash` and the whole
`network_meta` (raw source IP from API-client auth, provider session id, device
id, source service) before the row is hashed and written; actor, action,
resource, outcome and request/correlation ids stay. `FULL`, and an organization
that never saved settings, keep everything. This covers every audit write path
(HTTP tenant context, explicit entry values, workers) because it lives in
`Recorder.record`. Security events (the session-risk store) are not audit rows
and keep their hashes: the risk rules need them.

### 57.7 Feature-specific dead letters

One generic trigger function (`fleet_partner_track_feature_dead_letter`, args:
source type, status column, terminal statuses, category column, payload
columns) opens a register entry when a row enters a terminal-failure state,
refreshes it while the row moves between two terminal states, and resolves it
(`resolved_by='system'`, "Replayed: ...") when any path takes the row out.
Existing terminal rows are backfilled by the migration through the same helper
function. Sources added:

| source_type | table | terminal states |
|---|---|---|
| CRM_NOTIFICATION | crm_notification_operations | FAILED_PERMANENT, DEAD_LETTER |
| FINANCE_OPERATION | finance_operations | PERMANENT_FAILURE, DEAD_LETTER |
| PROVIDER_ALLOCATION | provider_allocation_instructions | FAILED_PERMANENT, DEAD_LETTER |
| PROVIDER_WITHDRAWAL | provider_withdrawal_requests | FAILED_PERMANENT, DEAD_LETTER |
| FINANCIAL_POSTING (payroll, invoice, expense, settlement postings) | financial_posting_operations | FAILED, DEAD_LETTERED |
| EXPORT | export_jobs | DEAD_LETTER (FAILED is a retry state) |
| IMPORT | bulk_imports | DEAD_LETTER (generic FAILED is a retry state) |
| DOCUMENT_RECONCILIATION | document_reconciliation_cases | DEAD_LETTERED |
| DOCUMENT_DELETION | document_deletion_requests | DEAD_LETTERED (FAILED retries) |
| SYNCHRONIZATION_CASE | synchronization_cases | DEAD_LETTER |
| SYNCHRONIZATION_PROJECTION | synchronization_projections (`reconciliation_status`) | DEAD_LETTER |
| SYNCHRONIZATION_EVENT | synchronization_dead_letters | OPEN (REPLAYED resolves) |
| EVENT_DELIVERY (W7 signed delivery) | event_deliveries | DEAD_LETTERED |

`payload_redacted` holds identifiers only (no payloads, notes, recipients or
bank destinations; the test asserts a recipient email and payload text never
reach the register). The operator list returns `sourceType` and `sourceTable`
for every entry; filtering on an unknown `sourceType` is now 422. Resolve works
unchanged for the new sources (audited). The existing `TestW3DeadLetterRegister`
still passes.

Not mirrored, deliberately: other operation tables with dead-letter states that
the brief did not name (restriction operations, search index jobs, recurring
occurrences, execution start / private execution / tracking conflicts,
marketplace decline follow-ups, finance projection reconciliation). Adding one
is one line in the migration's config array plus one entry in
`deadletters.sourceTables`.

### 64.5 Tax periods

`fleet_partner_tax_periods`: one row per organization and calendar month in the
organization's timezone (bounds stored as instants), `OPEN|CLOSED`, `closed_at`,
`closed_by`, `close_reason`, `step_up_reference`, version. A month without a row
is OPEN. A trigger makes a closed period immutable and undeletable (no reopen;
the spec defines none). Permissions `tax_periods.read` / `tax_periods.close`
(owner and finance manager).

Routes (flag `INVOICES_ENABLED`):
- `GET /tax-periods` (SENSITIVE): stored periods plus `currentPeriodKey` and
  `timezone`.
- `POST /tax-periods/:periodKey/close` (HIGH_RISK, idempotency required,
  step-up action `finance.tax_period.close`): reason 3-500 chars; only a period
  that has ended can be closed (`tax_period_not_ended`); closing twice is
  `tax_period_closed`; audited (`tax_period.closed`, before/after status,
  step-up reference) and announced (`tax_period.closed.v1`, catalogue and
  AsyncAPI updated). The spec does not ask for a separate approval, so the
  existing step-up pattern is used.

Posting guards (`tax_period_closed`, HTTP 409): issuing an invoice, crediting,
voiding and writing off a receivable refuse a posting dated in a closed period;
voiding an invoice whose issue date lies in a closed period is refused (before
any approval is raised and again at execution), since a void rewrites that
period's revenue: the answer is a credit note in the open period, which stays
allowed. Payments from the money authority are not blocked (they are
authoritative external facts).

Retention: the CUSTOMER-scope hold now keeps records while an invoice is
unsettled or issued in any period without a CLOSED record, replacing the
"current calendar month" approximation.

### 64.4 Field encryption with blind indexes

Single list: `internal/platform/sealedcolumns.Columns` (also feeds the backfill
targets and the section 28 inventory classifier).

- Sealed in place (`fce1.` envelope, column as AAD): identity email/phone and
  display copies, OTP challenge email/phone, staff invitation name/email/phone,
  organization user name, provider invitation email/phone, customer contact
  name/email/phone, authorized representative name/email/phone.
- Sealed as one pair in `location_sealed` (numeric columns NULL): tracking
  projections, proof records. Proof records stay append-only; the trigger now
  allows exactly the sealing (or reseal) rewrite.
- Blind indexes (HMAC-SHA256, kind-separated, email lowered):
  `corporate_identities.email_bidx/phone_bidx` (login lookups, partial unique
  indexes replicating the plaintext uniqueness) and
  `organization_staff_invitations.email_bidx` (unique pending invitation per
  email). Searches are `bidx = $idx OR (bidx IS NULL AND <legacy predicate>)`.
- Backfill: a migration cannot call the key service, so 000144 adds structure
  only. `StartFieldEncryptionBackfill` runs in the service (start + every
  `FIELD_ENCRYPTION_BACKFILL_INTERVAL`, no-op without a key) and
  `cmd/fieldcrypto-backfill` runs the same code. It seals legacy rows, fills
  missing blind indexes, reseals under a retired key, never overwrites a
  concurrent write, and is idempotent (test asserts a second run seals 0).
- Reads tolerate not-yet-backfilled rows: `fieldcrypto.OpenText` returns
  unsealed values as is.
- Privacy export opens sealed values; erasure also clears the staff invitation
  blind index.
- Left in plaintext with recorded reasons (inventory): coordinates of places
  (branches, operating locations, customer sites, order/route stops: spec 64.5
  operational data, needed by routing), the company's own business contact and
  addresses, contact timestamps. Details in the ADR-014 "Update (X2)" section.

The inventory now has 22 ENCRYPTED and 7 HASHED (blind index) entries; no
CONTACT_PII or LOCATION column falls back to the "pending review" justification.

## ADRs

No new ADR (nothing was blocked on infrastructure or a product decision).
ADR-014 gained an "Update (X2)" section.

## Changes outside fleet-partner-service

| File | What | Why | Compatibility |
|---|---|---|---|
| `docs/openapi/section22-finance-billing-payroll.openapi.json` | Regenerated (`go run docs/openapi/generate_sections22_23.go`) | New tax-period routes; regeneration also filled routes the committed file was missing (receivable ledger, etc.) | Generated document only |

## Config variables (X2 block, `.env.example`)

`FIELD_BLIND_INDEX_KEY` (empty = derived from the contact-hash secret),
`FIELD_ENCRYPTION_BACKFILL_ENABLED` (true), `FIELD_ENCRYPTION_BACKFILL_INTERVAL` (10m).

## Migrations (contiguous from 000142; renumber at merge)

- `000142_x2_feature_dead_letters` - source_type CHECK widened, generic trigger, 13 triggers, backfill
- `000143_x2_tax_periods` - tax periods, guard trigger, permissions
- `000144_x2_sealed_contact_location` - blind-index columns and unique indexes, `location_sealed`, proof sealing guard

`internal/section30contract/onboarding_migration_test.go` tip is `000144_x2_sealed_contact_location`, with markers for 000142-000144.

## Shared files touched (merge attention)

`internal/config/config.go` (X2 block at the end of `Config`, `Load()` and `Validate()`, plus `BlindIndexKey()`), `.env.example`, `cmd/main.go` (blind-index key install, backfill worker start), `internal/platform/riskregistry/registry.go`, `internal/platform/stepup/stepup.go`, `internal/events/section61_catalogue.go` + `docs/asyncapi/section61-events.asyncapi.json`, `internal/platform/audit/audit.go`, `internal/platform/fieldcrypto/backfill.go`, `docs/section28-sensitive-column-inventory.json` (generated; regenerate with `UPDATE_SENSITIVE_COLUMN_INVENTORY=1` after merging other migrations), section 22 and 27 OpenAPI files.

## Test results

DB `postgres://postgres@127.0.0.1:55432/fleet_test_x2` (migrated with
`go run ./cmd/test-migrate`), `ADMIN_OWNER_TEST_DATABASE_URL` =
`fleet_test_admin_x`.

- `gofmt` clean for every touched Go file (checked with CRLF stripped, the
  checkout is CRLF); `go build ./...` and `go vet ./...` clean.
- Full `go test -p 1 -count=1 -timeout 150m ./...` (fleet-partner-service):
  107 packages with tests, 106 passed; `internal/integration` failed two tests:
  - `TestTenantListRoutesRejectUnknownQueryAndBadPaging`: the new
    `GET /tax-periods` collection route was missing from
    `internal/platform/queryallow`. Fixed (registered with no filters, last
    commit); the test passes.
  - `TestCRMSchemaGuarantees`: "connect test database: context deadline
    exceeded" during the 20-minute integration run (environmental, the host
    is shared with other streams); it passes on re-run, together with the fixed
    test above.
- New X2 tests all pass: `TestX2AuditCapturePolicyNoneSuppressesNetworkMetadata`,
  `TestX2FeatureDeadLettersJoinTheRegister`, `TestX2TaxPeriodsAreRealRecords`,
  `TestX2SealedContactAndLocationColumns`, `TestTaxPeriodBoundsUseTheOrganizationTimezone`,
  the three `fieldcrypto` unit tests; the section 22, 27, 28, 30 and 61 contract
  tests pass with the new routes, migrations, inventory and event.
- No other module was changed. `-race` is unavailable on this host (no C
  compiler).
