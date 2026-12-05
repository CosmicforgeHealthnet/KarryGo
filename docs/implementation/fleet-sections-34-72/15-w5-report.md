# W5 report: security, privacy, audit (Sections 56, 64, 57.7, 71.6)

Branch `fleet-s34-w5`, base `cac3d38b`. Commits:

| Commit | Scope |
|---|---|
| `29b79467` | shared auth iss/aud/nbf + strict HS256 header; Fleet JWT rejection tests |
| `98a72f74` | envelope field encryption, sealed idempotency bodies, resource columns, webhook secrets, backfill, ADR-007 |
| `46a0536b` | security-event store, session risk, `/security-events` paging, audit outcome / ip / ua, denied-attempt audit, permission hashes, assignment device/session |
| `622e11be` | privacy execution worker, restricted notes, audit export, payout visibility, retention events and obligations, departure minimisation |
| `6ea83b5f` | restricted-notes list registered in the query allowlist |
| (latest) | governance OpenAPI regenerated; migration-tip replay markers for 000150-000154 |

## Rows closed

| Gap | Commit | Main files | Tests |
|---|---|---|---|
| 57.7 idempotency_records (encrypted body, resource_type/id) | `98a72f74` | `internal/platform/idempotency/idempotency.go`, `migrations/000132_w5_idempotency_resource.*` | `TestW5IdempotencyEncryptionAndBackfill`, `TestResourceOf` |
| 64.4 KMS/envelope encryption, key id | `98a72f74` | `internal/platform/fieldcrypto/envelope.go`, `backfill.go`, `cmd/fieldcrypto-backfill`, `internal/features/integrations/models/security.go`, ADR-007 | `TestEnvelope*`, `TestParseLocalKMSRejectsBadConfiguration`, `TestW5IdempotencyEncryptionAndBackfill` |
| 64.1 / 71.6.1 JWT iss/aud/nbf/alg tests | `29b79467` | `shared/go/auth/token.go`, `internal/app/w5_wiring.go` (`AccessSigner`) | `shared/go/auth/token_claims_test.go`, `internal/middleware/jwt_claims_test.go` |
| 56 /security-events (store, paging, filters) | `46a0536b` | `internal/platform/securityevents`, `internal/middleware/security_observer.go`, `migrations/000152_*`, governance `SecurityEvents` | `TestW5SecurityObserverEventsRiskAndAudit` |
| 56 session_risk_records + security.risk_detected | `46a0536b` | `internal/platform/securityevents/securityevents.go`, `RequireRiskStepUp`, auth `containRefreshReuse` | `TestW5SecurityObserverEventsRiskAndAudit`, `TestLevelIsExplainable` |
| 64.6 audit minimums | `46a0536b` | `migrations/000133_w5_audit_minimums.*`, `internal/platform/audit` (hash v2), staff role/binding hashes, marketplace assignment responses | `TestW5SecurityObserverEventsRiskAndAudit`, `TestHashVersion2CoversOutcomeAndNetworkHashes`, `TestPermissionSetHashIsOrderIndependent` |
| 56 privacy requests execute (export, erasure, worker, events) / 71.6.5 | `622e11be` | `internal/features/governance/{models/privacy_targets.go,repositories/privacy_execution.go,usecases/privacy_execution.go}`, `internal/app/w5_exports.go`, `migrations/000153_*` | `TestW5PrivacyRequestsExecute` |
| 56.4 retention_action.completed / failed | `622e11be` | `internal/platform/retentionexec/runner.go` | `TestW5RetentionEventsObligationsAndDeparture` |
| 64.5 retention vs disputes/claims/tax periods | `622e11be` | `internal/platform/retentionexec/obligations.go` | `TestW5RetentionEventsObligationsAndDeparture` |
| 56 provider departure minimisation | `622e11be` | `internal/features/governance/usecases/provider_departure.go`, `migrations/000154_*` | `TestW5RetentionEventsObligationsAndDeparture` |
| 64.3 visibility (payout switch, restricted tier, audit export) | `622e11be` | `fleetpartner/models` (`ApplyInternalPayoutVisibility`), governance restricted notes, exports `AUDIT_EVENTS` | `TestApplyInternalPayoutVisibility`, `TestW5PrivacyRequestsExecute` |

### Behaviour notes

- **Privacy execution.** Approving an EXPORT or ERASURE queues it
  (`execution_status`); the worker leases it (crash-safe), and:
  - EXPORT queues a `PRIVACY_SUBJECT` export (system-only type, 24h max
    life) with every organization-held field of the subject, restricted
    notes decrypted, and completes the request with a generated report;
  - ERASURE re-checks legal holds (blocks with `BLOCKED_BY_LEGAL_HOLD`),
    refuses a live relationship (`subject_relationship_active`, final
    failure + `privacy_request.execution_failed.v1`), anonymizes the
    registry targets in bounded batches, erases MEDICAL notes, keeps SAFETY
    notes and every protected class (financial, payroll, safety, incident,
    compliance, trip execution, audit), records each field in
    `fleet_partner_privacy_erasure_actions`, and completes with a report.
  - Manual completion with a hand-written report stays possible (for
    RECTIFICATION/RESTRICTION and as an override); `completion_source`
    tells them apart. Subject references: PROVIDER = membership id,
    CUSTOMER = customer contact id, ORGANIZATION_USER = organization user id.
  - Approving a privacy request now needs step-up (`privacy.execute`); the
    decision route moved from SENSITIVE to HIGH_RISK.
- **Security events** are written by `middleware.SecurityObserver`, mounted
  right after `ResolveTenant`. It also stamps session id and keyed IP / UA
  hashes on the tenant context, so every audit entry of a corporate request
  carries them. A step-up demand without a presented proof is not recorded
  (normal flow); a refused proof is.
- **Session risk** rules: `NEW_NETWORK_FOR_HIGH_RISK_ACTION`,
  `NEW_DEVICE_FOR_HIGH_RISK_ACTION` (MEDIUM alone, HIGH together),
  `AUTHORIZATION_DENIAL_BURST` (5 in 10 minutes, HIGH),
  `REFRESH_TOKEN_REUSE` (HIGH). Identical records are deduplicated for 15
  minutes. Risk never suspends anyone.
- **Retention obligations** (64.5): CUSTOMER scope is kept while the
  customer has an unsettled invoice or one issued in the current calendar
  month (open tax period); ORGANIZATION scope is kept while an open claim
  or dispute exists. Invoices are deliberately not an organization-wide
  blocker (an active company invoices every month, which would stop all
  organization-scoped retention). TEMPORARY artifacts are never blocked.
- **Departure minimisation**: REMOVED memberships older than the
  organization's PROVIDER_RECORD retention (floor 365 days) lose invitation
  contact details, leave reasons and MEDICAL notes once, unless a legal hold
  covers them. The employee number and membership row stay (payroll and
  audit history point at them); the platform identity is never touched.
- **Payout visibility**: `internalPayoutVisible` in the organization's
  `financialVisibilityPolicy`. Absent = unchanged behaviour (hidden by
  default). Present, it decides own earning / share / tips / allowances /
  bonuses and always withholds customer fare and commission rate.

## Rows not closed (or partially)

- **64.4 remaining plaintext personal columns** (contact names, emails,
  phones, coordinates in the inventory): they are equality-searched,
  deduplicated or indexed by their owning features; sealing needs blind
  indexes in those features. Documented in ADR-007. Sealed today: idempotency
  bodies, webhook secrets, restricted notes.
- **Cloud KMS**: no KMS exists in the platform; `LocalKMS` behind a `KMS`
  interface (ADR-007).
- **Retention for payroll periods / accounting periods**: Fleet has no
  closed-period record yet (W3 owns payroll entries); the open tax period is
  approximated as the current calendar month for invoices.
- **Audit IP/UA for non-HTTP actors** (workers, internal service calls) stay
  empty by design; `AuditCapturePolicy=NONE` in security settings is not yet
  applied to the new hashes.

## ADRs written

- `services/fleet-partner-service/docs/adr/ADR-007-w5-field-encryption-kms.md`
  ("ADR-007 (W5)"); renumber if another stream also took 007.

## Changes outside fleet-partner-service

| File | What | Why | Compatibility |
|---|---|---|---|
| `shared/go/auth/token.go` | Optional `Issuer`/`Audience`/`NotBefore` claims (`omitempty`), `TokenSigner.WithIssuerAudience`, nbf enforced when present, JOSE header must be HS256 | Spec 64.1 iss/aud/nbf/alg validation for Fleet tokens | Default signers neither stamp nor check iss/aud; every token producer in the repo already signs `{"alg":"HS256"}`, so the header check rejects nothing legitimate. `go build` passes for customer, dispatch, hauling, taxi, fleet, payment-wallet, referral, support-dispute and vendor services; `shared/go` tests pass. |
| `shared/go/auth/token_claims_test.go` | New tests | as above | test only |

## Config variables added (`internal/config/config.go`, W5 block; `.env.example`)

`JWT_ISSUER`, `JWT_AUDIENCE`, `FIELD_ENCRYPTION_KEY_ID`,
`FIELD_ENCRYPTION_KEYS` (must be set together), `PRIVACY_ERASURE_WORKER_ENABLED`
(false), `PRIVACY_ERASURE_BATCH_SIZE` (200), `SESSION_RISK_STEP_UP_ENABLED`
(false), `PROVIDER_DEPARTURE_MINIMISATION_ENABLED` (false).

## Migrations added

- `000132_w5_idempotency_resource` - resource_type / resource_id
- `000133_w5_audit_minimums` - outcome (default SUCCESS backfills every row), ip_hash, ua_hash
- `000134_w5_security_events_session_risk` - security events, session risk records (append-only)
- `000135_w5_privacy_execution` - execution columns, erasure actions, restricted notes, export types, permissions
- `000136_w5_provider_departure_minimisation` - personal_data_minimised_at

## Events added

`security.risk_detected.v1`, `privacy_request.completed.v1` (also for
executed requests), `privacy_request.execution_failed.v1`,
`privacy_request.blocked_by_legal_hold.v1` (worker path),
`retention_action.completed.v1`, `retention_action.failed.v1`,
`workforce.restricted_note.recorded.v1`, `provider.departure_data_minimised.v1`.
Names keep the `.v1` suffix like their neighbours (ADR-005 rename is W1/W7).

## Routes added / changed

- `GET /security-events` now cursor-paged with filters `eventType`,
  `severity`, `actorId`, `sessionId`, `source`, `from`, `to`, `cursor`,
  `limit` (queryallow registry updated).
- New: `GET|POST /providers/:membershipId/restricted-notes`
  (`workforce.restricted_notes.read|manage`, SENSITIVE).
- `POST /privacy-requests/:requestId/decisions` now HIGH_RISK + step-up.
- `POST /exports` accepts `AUDIT_EVENTS` (requires `audit.read`, sensitive
  step-up, 24h life); `PRIVACY_SUBJECT` is refused there (workflow only).

## Test results

DB: `postgres://postgres@127.0.0.1:55432/fleet_test_w5` (migrated with
`go run ./cmd/test-migrate`).

- `gofmt` clean for every touched Go file; `go vet ./...` and
  `go build ./...` clean.
- `go test -p 1 -count=1 -timeout 120m ./...` (fleet-partner-service):
  102 packages with tests, 99 passed on the full run; the 3 failing
  packages were then fixed or explained:
  - `internal/section24_33contract` (governance OpenAPI parity) - fixed by
    regenerating `docs/openapi/section28-56-governance.openapi.json`; passes.
  - `internal/section30contract` `TestMigrationReplay_LatestMigrationRollbackAndReapply`
    - tip moved to 000154 with W5 markers; passes.
  - **Still failing, by design of the reserved ranges:**
    `internal/platform/migrationlint` `TestLoadMigrations_RealDirectoryLoadsAndPairs`
    and `internal/section30contract` `TestInventory_NumberingAndPairingIsClean`
    require strictly sequential numbers; 000107-000149 belong to W2/W3/W4
    and are absent on this branch. They pass once the coordinator merges or
    renumbers the streams. The migration-tip test (now expecting 000154) will
    also need the final tip on merge.
- The default 10-minute `go test` timeout is too short for
  `internal/integration` on this host (the first run timed out at 10m);
  with `-timeout 120m` the whole integration package passed.
- `TestSection24AnalyticsRecommendationsAutomationAndGovernance` failed once
  ("jobs [AUTOMATION_RULE_EXECUTE] did not drain") in one full run and
  passed in isolation and in the next full run: a timing-sensitive drain
  loop, not related to W5 changes.
- New W5 tests (all pass): `TestW5PrivacyRequestsExecute`,
  `TestW5SecurityObserverEventsRiskAndAudit`,
  `TestW5IdempotencyEncryptionAndBackfill`,
  `TestW5RetentionEventsObligationsAndDeparture`,
  `TestCorporateBearer_RejectsBadTokens`, `TestCorporateBearer_RejectsRevokedSession`,
  `TestCorporateBearer_IssuerAudienceOptional`, fieldcrypto `TestEnvelope*`,
  securityevents `TestLevelIsExplainable`, audit hash v2 / permission hash
  tests, `TestResourceOf`, `TestApplyInternalPayoutVisibility`,
  shared auth `token_claims_test.go`.
- `shared/go` tests pass; `go build` passes for every service importing
  `shared/go/auth`.
- `-race` is unavailable on this host (no C compiler / cgo).
