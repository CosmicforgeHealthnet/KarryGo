# W8 report: changes outside fleet-partner-service (gaps 60-1, 60-2, 60-4, 60-5, 60-6, 60-7)

Branch `fleet-s34-w8`, based on `cac3d38b`. fleet-partner-service was not edited.
Receivers follow W7's frozen contract
(`docs/implementation/fleet-sections-34-72/EVENT-CONSUMER-CONTRACT.md` on `fleet-s34-w7`):
`POST /internal/fleet-events/v1/events` at the service root, signed with
`shared/go/serviceauth`, caller must be `fleet-partner-service`, Section 61 envelope, eventId dedupe
in an inbox, 200 for accepted, duplicate or unknown type, 4xx for permanent errors, 5xx to retry.

Every behaviour change is behind a flag that defaults to false. Every migration is additive and
can be reversed.

## Rows closed / partly closed

| Gap | Status | Where |
|---|---|---|
| 60-1 | Closed on the receiving side (Fleet's W7 producer delivers) | shared `fleetevents`; dispatch, taxi, hauling, analytics, notification |
| 60-2 | Partly closed: `support.case.changed` and `wallet.entry.posted` produced; availability and verification BLOCKED (no Fleet route) | support-dispute, payment-wallet |
| 60-4 | Closed behind a flag | support-dispute |
| 60-5 | W8 half closed: WALLET_ENTRY read added; allocation, sub-wallet and withdrawal events already existed in Wallet (Fleet needs the projection mapping: W7) | payment-wallet |
| 60-6 | Closed | driver-hauling-service |
| 60-7 | BLOCKED: Fleet has no internal command route for emergency restriction, lift or audit export | none |

## Per service

### shared/go (new package `fleetevents`)
Commits `09fb9dd2`, `246616eb`.
- `fleetevents/envelope.go`: Section 61 envelope, `Decode`/`Validate`, and `NormalizeType`, which tolerates a `.vN` suffix.
- `fleetevents/inbox.go`: an inbox table owned by each service, with the shape documented in code, plus optional redaction (`RedactSensitive` drops `data` for confidential, restricted or personal events and drops `actor.id`).
- `fleetevents/handler.go`: the signed receiver and the contract's status semantics. `Permanent(err)` gives 422; any other error gives 503 and the event is not recorded, so a retry or replay processes it for real.
- `fleetevents/restriction.go`: `RestrictionFor` / `RestrictionProcessor` map Fleet eligibility events onto the authority-restriction projections that Dispatch, Taxi and Hauling already enforce:
  - organization `suspended/restricted/closing_started/closed` -> `ORGANIZATION` APPLIED; `activated/reactivated/reinstated/ACTIVE` -> CLEARED. `organization.status_changed` uses `data.status`.
  - `provider_membership.*` and `organization.provider.*` (suspended/removed/ending/ended/expired/cancelled -> APPLIED; activated/reactivated -> CLEARED) -> `PROVIDER` keyed by the membership id. This is Taxi's existing convention (`{PROVIDER, membershipId}`), so a membership block stops that organization's work but not the provider's own independent work.
  - `asset.blocked/restricted/retired/archived`, `organization.asset.blocked` -> `ASSET` APPLIED; `asset.returned_to_service`/unblocked -> CLEARED, keyed by `data.platformVehicleReference|platformVehicleId|vehicleReference|vehicleId|truckId`. If none of these is present the event is skipped (outcome `IGNORED:NO_PLATFORM_REFERENCE`). A Fleet asset id would block nothing.
  - `data.serviceCategory` (HAULAGE is treated as HAULING), when present, routes membership and asset events to the right service only.
  - The operation reference is `fleet-event:<eventId>` and the source version is the aggregate version, so the projection itself dedupes redeliveries and refuses an older event that would undo a newer one.
- Tests: `fleetevents_test.go` (decode, normalization, mapping matrix, redaction, and the handler against real PostgreSQL covering dedupe, unknown type, foreign caller, unsigned, malformed, permanent and transient). PASS.

### driver-dispatch-delivery-service
Commit `c8873db8`.
- Flag `DISPATCH_FLEET_EVENTS_CONSUMER_ENABLED=false`. Fleet is authenticated with the existing `FLEET_PARTNER_SERVICE_SECRET`, and config refuses to start if the flag is on and the secret is missing.
- Migration `000081_fleet_event_inbox` (up/down): `dispatch_fleet_event_inbox`.
- `internal/features/restrictions/fleet_events.go` (`FleetEventApplier`), `internal/router/router.go` (wiring), `internal/config/config.go`, `.env.example`.
- `internal/features/marketplace/eligibility.go`: `ValidateProvider` now also checks `{PROVIDER, organizationMembershipId}`. Every caller (marketplace accept, private execution, the internal eligibility route) already passes it.
- Gates now enforced from events: organization and membership in marketplace and private-execution eligibility; asset in vehicle eligibility. The online gate is unchanged (provider-level only).
- Test: `restrictions/fleet_events_integration_test.go` (suspend, duplicate, reinstate, late older event superseded, membership scoped to the organization and not restricting the provider globally, other category ignored, asset blocked, unrelated event ignored, 7 inbox rows). PASS.

### driver-taxi-service
Commit `fb80102a`.
- Flag `TAXI_FLEET_EVENTS_CONSUMER_ENABLED=false`. Needs a `fleet-partner-service` entry in `TAXI_SERVICE_SECRETS` (validated).
- Migration `032_fleet_event_inbox` (up/down).
- `restrictions/fleet_events.go`, `cmd/main.go` (root route), `internal/config/config.go`, `.env.example`.
- The managed-execution and private-execution gates already check ORGANIZATION, PROVIDER, membership and ASSET, so they need no change.
- Test: same integration test as Dispatch. PASS.

### driver-hauling-service
Commit `b4784766`.
- Flag `HAULING_FLEET_EVENTS_CONSUMER_ENABLED=false`. Needs a `fleet-partner-service` entry in `HAULING_SERVICE_SECRETS` (validated).
- Migration `037_fleet_event_inbox` (up/down).
- `restrictions/fleet_events.go`, `cmd/main.go`, `internal/config/config.go`, `.env.example`.
- `privateexecution/service.go`: also checks `{PROVIDER, organizationMembershipId}` and skips empty subjects.
- The marketplace matcher already skips ASSET-restricted trucks (global), so blocked vehicles stop matching. Known gap, not closed: the hauling marketplace matcher does not know a provider's organization, so an ORGANIZATION restriction is enforced at private execution only, not in open marketplace matching.
- 60-6: `fleetauthority/http.go` provider resolve now returns `matchClassification` alongside the unchanged `outcome`:
  - `no_match`: neither contact matches.
  - `single_match`: both contacts match the same provider.
  - `split_match`: the contacts match different providers (legacy CONFLICT).
  - `ambiguous_match`: only one contact matches (still legacy MATCHED).
- Tests: `restrictions/fleet_events_integration_test.go`, `fleetauthority/resolve_classification_test.go`, and an extended `fleetauthority/sponsored_integration_test.go` (single, ambiguous and no match against PostgreSQL). PASS.

### support-dispute-service
Commit `ef5b5e8f`.
- 60-4: flag `SUPPORT_DISPUTE_FLEET_COMPLAINT_READ_ENABLED=false`.
  - `GET /admin/complaints/:id` is now registered on the authenticated admin group with a per-caller dispatcher. admin-backoffice gets the unchanged full read.
  - fleet-partner-service, when the flag is on, gets a minimized view (id, organization_reference, service_type, category, priority, status, source_version, timestamps) and only when `organization_reference` equals `X-Organization-ID`. A missing header gives 400; another or no organization gives 404.
  - Every other caller gets 403.
  - Fleet's existing `SupportDisputeReferenceClient` already sends `X-Organization-ID`, so Fleet needs no change.
  - Files: `support/usecases/organization_complaint_read.go`, `support/http/organization_complaint_read.go`, `support/http/routes.go` (variadic `RouteOption`, backward compatible), `config`, `cmd/main.go`.
- 60-2: migration `012_fleet_support_case_outbox.sql` (down in `migrations/down/`).
  - A deferred constraint trigger on `complaints` appends one `support.case.changed` row per (complaint, admin_version) to `support_fleet_case_outbox` (shared outbox shape) in the same transaction, for organization cases only.
  - The payload is exactly the body Fleet's `POST /internal/fleet-partner/v1/support/events` binds: eventId, caseId, eventType, status, priority, ownerReference, sourceVersion, safePayload. It carries no description and no complainant contact.
  - Relay flag `SUPPORT_DISPUTE_FLEET_CASE_EVENTS_ENABLED=false` uses the existing `SUPPORT_DISPUTE_FLEET_PARTNER_SERVICE_URL`/`_SECRET`.
  - Publisher `support/clients/fleet_case_events.go` signs as `support-dispute-service` and sets `X-Organization-ID` from the payload.
  - The trigger writes rows even while the relay is off. They wait as PENDING and are drained once the relay is enabled.
- Tests: `support/http/organization_complaint_read_test.go`, `support/http/fleet_case_events_test.go` (PostgreSQL plus a signed fake Fleet). PASS.
- Fleet-side prerequisite: Fleet's internal verifier must trust `support-dispute-service`.

### payment-wallet-service
Commit `b819ed47`.
- 60-5 read: `GET /api/v1/payment-wallet/internal/finance/organizations/:organizationId/ledger-entries` on the existing finance internal group, which already has caller allowlist, nonce and RBAC `finance.transaction.view`.
  - Query parameters: `ownerType` (`ORGANIZATION_WALLET`/`PROVIDER_EARNING`; `PLATFORM` is refused), `ownerReference`, `currency`, `afterPostedAt`+`afterEntryId` cursor, `limit` (at most 500).
  - Scoped by `finance_ledger_accounts.organization_id`, so sub-wallets (PROVIDER_EARNING accounts) are included.
  - Files: `finance/repositories/ledger_entries.go`, `finance/usecases/ledger_entries.go`, `finance/http/handler.go`, `finance/models/models.go` (`LedgerEntry`).
- 60-2 `wallet.entry.posted.v1`: flag `PAYMENT_WALLET_WALLET_ENTRY_EVENTS_ENABLED=false`.
  - A `LedgerRepository` post observer (`finance/repositories/ledger.go`, `finance/usecases/wallet_entry_events.go`) appends one event per organization-wallet or sub-wallet line to the existing `finance_outbox` in the posting's own transaction. Platform lines are never announced.
  - Events are delivered by the existing finance outbox relay to Fleet `/finance/events`.
- Allocation, sub-wallet and withdrawal events already exist: `wallet.provider_subwallet.created`, `wallet.provider_allocation.posted`, `wallet.withdrawal.*`. No change was needed in Wallet.
- No Fleet event consumer was added. Wallet and sub-wallet provisioning is already synchronous (`POST /wallets/ensure`, `/earning-accounts/ensure` called by Fleet), so an event-driven second path would duplicate it, which the brief forbids.
- Test: `internal/integration/w8_wallet_entries_test.go` (events per organization line only, payload amount, cursor paging, PLATFORM refused). PASS.

### analytics-service
Commit `89906b6c`.
- Flag `ANALYTICS_FLEET_EVENTS_ENABLED=false`. Fleet signs with its existing `ANALYTICS_SERVICE_SECRETS` entry.
- Migration `012_fleet_events.sql` (down in `migrations/down/`): `analytics_fleet_events` (inbox shape plus type/time and org/time indexes).
- `internal/features/fleetevents`: curated storage, one row per event, payload and actor id redacted for sensitive classes.
- Test: `fleetevents_test.go` (duplicate ignored, personal event stored without payload, operational payload kept). PASS.

### notification-service
Commit `2c6b589a`.
- Flag `NOTIFICATION_FLEET_EVENTS_ENABLED=false`. Fleet signs with its `NOTIFICATION_SERVICE_SECRETS` entry.
- Migration `013_fleet_event_inbox.sql`, which can be re-run (the runner applies every file). The down script is in `migrations/down/` (the runner skips directories).
- `internal/features/fleetevents`: an audit inbox only. Nothing is sent, so backfill can never notify anyone.
- Test: `fleetevents_test.go` (once only, redacted, backfill flag stored, non-Fleet caller refused). PASS.

## Blocked: needs the coordinator or W7 (Fleet routes do not exist)
1. `provider.availability.changed`: Fleet exposes no ingest route. Marketplace `/events` is a closed set of trip and request types, and `/tracking/events` is trip tracking.
2. `provider.verification.changed` / `vehicle.verification.changed`: `/organization-verification/events` accepts only `organization.verification.*` and ignores everything else.
3. `wallet.entry.posted` and the existing `wallet.provider_allocation.*`, `wallet.provider_subwallet.*` and `wallet.withdrawal.*` reach `/finance/events`, but `ProjectionTypeForEvent` maps none of them. Fleet answers 422 and Wallet retries until the row is dead-lettered. W7 needs to add the projection mapping (60-5) before `PAYMENT_WALLET_WALLET_ENTRY_EVENTS_ENABLED` is turned on.
4. 60-7: Fleet has no internal command for organization emergency restriction, lift or audit export. Its owner-command executor (`admininvestigations`) handles only OPEN_INVESTIGATION, RECORD_FINDING and CLOSE_INVESTIGATION. The admin-backoffice owner-command bridge is generic and can call such commands once Fleet adds them. Nothing was added on the admin side, to avoid a command with no receiver.
5. Payload fields W7 should add so the eligibility consumers can act:
   - `data.platformVehicleReference` on asset events. Today's `asset.blocked` payload carries only Fleet's `assetId`, so the consumers skip it.
   - `data.serviceCategory` on membership events (optional, routes to the right service).
   - `data.membershipId` (optional; the aggregate id is used otherwise).
6. Fleet must list `support-dispute-service` in its internal service secrets for the support-event relay.

## Config variables added (all default false)
`DISPATCH_FLEET_EVENTS_CONSUMER_ENABLED`, `TAXI_FLEET_EVENTS_CONSUMER_ENABLED`,
`HAULING_FLEET_EVENTS_CONSUMER_ENABLED`, `SUPPORT_DISPUTE_FLEET_COMPLAINT_READ_ENABLED`,
`SUPPORT_DISPUTE_FLEET_CASE_EVENTS_ENABLED`, `PAYMENT_WALLET_WALLET_ENTRY_EVENTS_ENABLED`,
`ANALYTICS_FLEET_EVENTS_ENABLED`, `NOTIFICATION_FLEET_EVENTS_ENABLED`.

## Migrations added (none in Fleet)
- Dispatch `000081_fleet_event_inbox`
- Taxi `032_fleet_event_inbox`
- Hauling `037_fleet_event_inbox`
- Support `012_fleet_support_case_outbox`
- Analytics `012_fleet_events`
- Notification `013_fleet_event_inbox`

## Test results (real PostgreSQL 18 on 127.0.0.1:55432; port 5432 never used)
Databases: `dispatch_test_w8`, `taxi_test_w8`, `hauling_test_w8`, `support_test_w8`, `analytics_test_w8`,
`notification_test_w8`, `wallet_test_w8`, `shared_test_w8`. Each was recreated empty before its full run;
Dispatch was migrated with `go run ./cmd/test-migrate`.

| Module | `go build`/`go vet ./...` | `go test -p 1 -count=1 ./...` |
|---|---|---|
| shared/go (`./fleetevents`) | ok | PASS |
| driver-dispatch-delivery-service | ok | 41 ok; `migrations` timed out once (600 s) in `TestVendorOwnedHandoverPostgresMutationVerificationRaces` while 3 other suites loaded the cluster; that test and the whole package then PASSED on re-run. Not touched by W8. |
| driver-taxi-service | ok | PASS (exit 0) |
| driver-hauling-service | ok | PASS (exit 0); fleetauthority re-run after the 60-6 change: PASS |
| support-dispute-service | ok | all PASS except one timing flake: `secureadmin/TestSupportSOSIsSafetyEvidenceAndEscalatable` ("context deadline exceeded" under load); PASSED alone and on a full package re-run |
| analytics-service | ok | PASS (exit 0) |
| notification-service | ok | PASS (exit 0) |
| payment-wallet-service | ok | PASS (exit 0) |

`-race` is not available on this Windows host (no C compiler). gofmt was checked on the staged,
LF-normalized blobs of every touched file. The working tree uses CRLF (`core.autocrlf=true`), which
makes `gofmt -l` report every untouched file.
