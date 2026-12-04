# X4 report: platform-event producers (60-2), hauling marketplace restrictions, realtime audiences (60-8)

Branch `fleet-close-x4`, based on staging `3c966170`. Fleet test DB `fleet_test_x4`; other services
used their own disposable databases on `127.0.0.1:55432` (listed under Verification).

Every behaviour change outside Fleet is behind a flag that defaults to false. Every migration is
additive and has a down file. No new transport was invented: producers use `shared/go/outbox`
(transactional outbox + signed `serviceauth` HTTP relay), Fleet's realtime publication uses Fleet's
existing signed event-delivery worker.

## Rows closed

| Item | Status | Where |
|---|---|---|
| 60-2 producers: `provider.availability.changed` | Closed behind flags | dispatch, taxi, hauling |
| 60-2 producers: `provider.verification.changed` / `vehicle.verification.changed` | Closed behind flags where the service owns the state | dispatch, hauling, verification-compliance (taxi owns no verification decision and is not a registered producer of them) |
| 57.2 `provider_availability_projections` | Built (ADR-015 amended) | fleet-partner-service `000142` |
| Fleet ingest of unknown subjects | Fixed: accepted and ignored, never an error loop | fleet-partner-service |
| Hauling open-marketplace organization/membership restriction | Closed (no flag: it only enforces restrictions Fleet already applied, and only for providers with an ACTIVE organization link) | driver-hauling-service |
| 60-8 realtime audience | Closed behind flags | notification-service API + fleet-partner-service consumer and token route |

## Design

### One producer implementation (`shared/go/fleetevents/platform_producer.go`)

`fleetevents` already held the receiving side of the Fleet event contract; the producing side for
Fleet's `POST /internal/fleet-partner/v1/platform-events` (added by W7) now lives beside it, so the
four producers share one implementation instead of four copies.

- `PlatformOutbox.Emit(ctx, tx, event)` runs in the caller's transaction:
  1. next source version from a service-owned counter table keyed (organization, event type,
     subject), via one `INSERT ... ON CONFLICT DO UPDATE ... WHERE last_state IS DISTINCT FROM
     EXCLUDED.last_state RETURNING source_version`;
  2. no row returned means the subject is already in that state: nothing is written. This is what
     stops hauling's heartbeat (which re-marks AVAILABLE every beat) and taxi's trip sub-states from
     producing events, without touching those code paths;
  3. the Section 61 wire envelope (the exact shape Fleet sends to its own consumers, `data` with
     `subjectReference`, `sourceVersion`, `availabilityState`/`verificationState`, `providerId`,
     `vehicleId`, `ownerService`, `reasonCode`) is appended to a service-owned outbox table in
     `shared/go/outbox` shape.
- Contiguous versions matter: Fleet opens a reconciliation case on a version gap. A counter in the
  same transaction gives gapless versions per subject (a rolled-back change rolls the counter back).
- `EmitForOrganizations` / `EmitForLinkedOrganizations` emit once per organization the provider is
  ACTIVELY linked to (the service's own link table, queried in the same transaction). A provider
  with no organization link emits nothing: the producing services can tell, so they do.
- `Relay` builds the existing `outbox.NewHTTPPublisher` + `outbox.NewWorker` (lease, SKIP LOCKED,
  capped backoff, dead-letter after 100 attempts), path `/internal/fleet-partner/v1/platform-events`.
- Normalized states. Availability: ONLINE / OFFLINE / UNAVAILABLE (on-a-job sub-states are ONLINE;
  Fleet derives BUSY from its own assignments). Verification: PENDING / VERIFIED / REJECTED /
  SUSPENDED / EXPIRED (`NormalizeVerificationState`).

Why a new outbox table per service rather than the existing `referral_outbox`: the referral outbox is
the referral programme's feed (its relay has no event-type filter today, so adding Fleet rows there
would deliver them to referral-service). The table shape is the shared one; only the name differs.

### Fleet ingest (`internal/features/synchronization/platform_events.go`)

Before W7's validation, the ingest now resolves the subject against Fleet's own records:
provider events by `(provider_service, provider_id)` in a live membership (scoped to the envelope's
organization when given), vehicle events by `fleet_partner_assets.platform_vehicle_id`.

- Not managed by Fleet (unknown provider, unknown organization, a provider of a different service):
  outcome `IGNORED`, recorded in the inbox (so a redelivery is `DUPLICATE`), nothing projected,
  HTTP 202 with `ignored: true`. Previously an unknown organization would have been written as an
  orphan projection row (no FK), and nothing errored either way; now nothing is written. Producers
  never see an error for an unknown subject, so they cannot loop.
- `verification-compliance-service` cannot know a provider's Fleet organization (none of its
  provider, document, case or decision tables carries one). It emits with no organization and
  `ownerService` set from the authority; Fleet resolves the organization from the owning service's
  membership (or the asset), then validates the envelope as before.
- `provider.availability.changed` also upserts `fleet_partner_provider_availability_projections`
  (migration `000142`) in the same transaction, forward-only by source version.
- `GET /providers/{id}/availability` reads the row as one more input (`inputs.providerState`):
  OFFLINE -> BLOCKING `PROVIDER_OFFLINE`, UNAVAILABLE -> BLOCKING `PROVIDER_UNAVAILABLE`. No row ->
  exactly the previous derivation (the fallback). ADR-015 amended accordingly.

### Hauling open-marketplace restriction

W8's consumer stores Fleet restrictions keyed `{ORGANIZATION, orgId}` and `{PROVIDER, membershipId}`;
the matcher only checked `{PROVIDER, providerUUID}` with no organization, so those restrictions
applied at private execution only. `restrictions.Service.ProviderOrganizationRestricted(providerID)`
joins the provider's ACTIVE `hauling_organization_provider_links` with APPLIED restrictions on the
link's organization or membership id. The booking usecase calls it (through an optional
`OrganizationRestrictionGate` interface, so existing fakes stay valid) in `eligibleProviders`
(open-marketplace matching) and in `AcceptBooking`. Going online is unchanged.

Decision worth knowing: this deliberately differs from W8's Taxi convention ("a membership block
stops that organization's work but not the provider's own independent work"). In hauling an
organization-linked provider has exactly one live relationship and the task asked for the
marketplace matcher to honour it; a provider with no ACTIVE link is unaffected.

### Realtime audiences (60-8)

Spec requirement: Section 60 table, notification-service row: "register realtime audience"; Section
68 (required changes to existing services) lists "Organization/user/provider audiences". W7 recorded that notification-service had no API.

notification-service (`internal/features/realtimeaudiences`, migration `014`):
- `PUT /api/v1/notifications/realtime/audiences/:audienceKey` register/update (members replaced
  atomically, sorted-hash compared, re-registering identical members is a no-op `changed:false`,
  a removed audience is reactivated), `GET` read, `DELETE` remove (idempotent),
  `POST .../:audienceKey/publish` with `idempotency_key`, `event_type`, `title`, `body`, `data`.
- HMAC (`serviceauth`, `NOTIFICATION_SERVICE_SECRETS`) plus caller allowlist
  `NOTIFICATION_REALTIME_AUDIENCE_CALLERS` (default `fleet-partner-service`). Audiences are owned
  per caller: another service can neither read, change nor publish to them.
- Publish fans out to members through the existing `WebSocketHub.SendRealtime` (the same recipient
  type/id pair `/realtime/token` issues tokens for), recorded once per (caller, idempotency key), so
  a retried publish is never re-sent. Members containing "." are refused (the realtime token format
  could never authenticate them).
- Limitation inherited, not introduced: the hub is in-memory per process, so with several replicas a
  publication reaches only sockets on the replica that handled it. Publications carry references;
  clients refetch through Fleet.

fleet-partner-service (`internal/features/realtime`, migration `000143`):
- A new in-process consumer `notification-realtime` is added to the event subscriptions when
  `FLEET_REALTIME_AUDIENCES_ENABLED` (patterns `FLEET_REALTIME_EVENT_PATTERNS`). A
  `events.RoutingDeliverer` sends its deliveries to `realtime.Deliverer` instead of the HTTP
  deliverer, so it gets per-aggregate ordering, retries, dead-letter and replay for free.
- For each delivery: sync the organization's audience (`fleet-org-<org>-operations`, members = ACTIVE
  `fleet_partner_organization_users`, recipient type `fleet_organization_user`; PUT only when the
  staff hash changed, DELETE when no active staff remain), then publish references only (eventId,
  eventType, aggregate type/id/version, organizationId, occurredAt) with idempotency key = eventId.
  A 404 on publish (notification-service lost the audience) clears the stored hash and retries.
  Backfilled deliveries and platform-scoped events are acknowledged without publishing.
- `POST /fleet-partner/v1/realtime/token` (permission `organization.read`) returns a realtime token
  for the caller's own organization-user id, plus the websocket path and audience key. Not found
  while the flag is off.
- Config validation refuses the flag without `FLEET_EVENT_DELIVERY_ENABLED` and the
  notification-service client.

## Changes outside fleet-partner-service

| Module | File(s) | Change | Why | Compatibility |
|---|---|---|---|---|
| shared/go | `fleetevents/platform_producer.go` (+test) | `PlatformOutbox` producer: contiguous versions + state de-dupe, wire envelope, outbox append, `EmitForOrganizations`, `EmitForLinkedOrganizations`, `Relay`, `NormalizeVerificationState` | One producer for the four services (60-2) | New file; nothing existing changed |
| driver-hauling-service | `migrations/038_fleet_platform_events.{up,down}.sql` | `hauling_fleet_platform_outbox`, `hauling_fleet_platform_event_versions` | Producer tables | Additive |
| driver-hauling-service | `provider_availability/repositories/postgres_authority.go` | `SetAuthorityState` in a tx; `WithPlatformEvents` emits availability for ACTIVE org links | 60-2 | Without the producer, same single upsert as before |
| driver-hauling-service | `provider_approval/repositories/postgres_repository.go` | Approval emits provider VERIFIED and VERIFIED for each truck it activates (ACTIVE truck links) | 60-2 | Same tx; no producer = unchanged |
| driver-hauling-service | `restrictions/restrictions.go`, `booking/usecases/booking_service.go` | `ProviderOrganizationRestricted`; matcher and accept refuse org/membership-restricted providers | Task item 2 | Only affects providers with ACTIVE org links and APPLIED Fleet restrictions |
| driver-hauling-service | `internal/config/config.go`, `cmd/main.go`, `.env.example` | `HAULING_FLEET_PLATFORM_EVENTS_ENABLED` (default false); relay over `FLEET_PARTNER_SERVICE_URL/CALLER/SECRET` | Flag + wiring | Validation requires URL+secret only when on |
| driver-dispatch-delivery-service | `migrations/000082_fleet_platform_events.{up,down}.sql` | Producer tables | | Additive |
| driver-dispatch-delivery-service | `internal/fleetplatform/fleetplatform.go` (+test) | Linked-organization SQL, state mapping (not cleared to go online = UNAVAILABLE), emit helpers, relay | 60-2 | New package |
| driver-dispatch-delivery-service | `availability/repository.go` | SetOnline/SetOffline/SetBusy/SetVerifiedToGoOnline run in a tx with the event when the producer is set | 60-2 | No producer = same single statements |
| driver-dispatch-delivery-service | `verification/repository.go` | `SuspendProvider` emits SUSPENDED in its tx; `UpdateProviderVerificationStatus` emits the normalized status | 60-2 | As above |
| driver-dispatch-delivery-service | `vehicle/repository.go`, `internal/router/router.go` | Admin bike decision emits vehicle verification; router builds the vehicle repository explicitly (same as `vehicle.NewHandler`) to attach the producer | 60-2 | Behaviour of the handler unchanged |
| driver-dispatch-delivery-service | `internal/config/config.go`, `.env.example` | `DISPATCH_FLEET_PLATFORM_EVENTS_ENABLED` (default false) | | |
| driver-taxi-service | `migrations/033_fleet_platform_events.{up,down}.sql` | Producer tables | | Additive |
| driver-taxi-service | `provider_availability/repositories/operational_state_repository.go` (+test) | `Transition` emits availability for ACTIVE org links in the caller's tx, or its own tx when none is passed | 60-2 | No producer = unchanged |
| driver-taxi-service | `admininterventions/executor.go`, `cmd/main.go`, `internal/config/config.go`, `.env.example` | Forced-offline admin intervention emits too; `TAXI_FLEET_PLATFORM_EVENTS_ENABLED` (default false) | | |
| verification-compliance-service | `migrations/000007_fleet_platform_events.{up,down}.sql` | Producer tables (organization always '') | | Additive |
| verification-compliance-service | `assetcapability/repository.go` (+test) | Provider standing upsert, provider expiry, document status, document expiry now run in a tx and emit (owning service named, no organization) | 60-2 | Same SQL; expiry now returns rows to emit them |
| verification-compliance-service | `internal/config/config.go`, `cmd/main.go`, `.env.example` | `VERIFICATION_COMPLIANCE_FLEET_PLATFORM_EVENTS_ENABLED` (default false), relay over the existing `..._FLEET_EVENTS_URL/SECRET` | | |
| notification-service | `migrations/014_realtime_audiences.sql`, `migrations/down/014_...` | Audiences, members, publications | 60-8 | Idempotent, additive |
| notification-service | `internal/features/realtimeaudiences/` (+test), `cmd/main.go`, `internal/config/config.go`, `.env.example` | Audience API over the hub; `NOTIFICATION_REALTIME_AUDIENCES_ENABLED` (default false), `NOTIFICATION_REALTIME_AUDIENCE_CALLERS` | 60-8 | Routes absent while off |

### Fleet changes (to receive / to call)

- `synchronization/platform_events.go`: subject resolution, IGNORED outcome, availability projection upsert.
- `providers/usecases/availability.go`: `inputs.providerState`, `PROVIDER_OFFLINE` / `PROVIDER_UNAVAILABLE`.
- `migrations/000145_provider_availability_projections`, `000146_realtime_audiences`; tip test markers.
- `events/delivery_worker.go`: `RoutingDeliverer`. `app/event_delivery.go`: realtime subscription and deliverer routing.
- `features/realtime/`: deliverer, notifier, token handler; `app/wiring.go`: token route.
- `config`: X4 block `FLEET_REALTIME_AUDIENCES_ENABLED`, `FLEET_REALTIME_EVENT_PATTERNS` (+validation, test); `.env.example`.
- ADR-015 amended. No new Fleet event names (the three platform events were already registered), so
  the Section 61 catalogue and AsyncAPI are unchanged.

### Operator enablement

Producer side (per service): set its flag, plus the Fleet URL and the secret Fleet trusts for it.
Fleet side: the producer must be in Fleet's service secrets and in
`FLEET_PLATFORM_EVENTS_ALLOWED_CALLERS` (default already lists the four services); synchronization
must be enabled (the ingest answers 503 otherwise, which the relays retry). Realtime: enable
`NOTIFICATION_REALTIME_AUDIENCES_ENABLED` with `fleet-partner-service` in
`NOTIFICATION_SERVICE_SECRETS`, then `FLEET_EVENT_DELIVERY_ENABLED` + `FLEET_REALTIME_AUDIENCES_ENABLED`
with the notification-service client configured.

## Known limits (not blocked, recorded)

- Raw-SQL availability writes that bypass the repositories are not instrumented: taxi
  `ReopenForRecovery` (scheduled-risk recovery to OFFLINE) and the Taxi Goods offer/transition SQL
  (all within ONLINE, so no event is lost there); dispatch `SuspendAllBikesForProvider` (bulk, not
  transactional today; the provider suspension itself is emitted). Hauling profile submission
  (PENDING) runs outside a transaction and is not emitted; approval is.
- verification-compliance emits per document, so a vehicle's state is its latest document decision.
- A provider moving to a new organization starts a new (org, subject) version series at 1.
- Realtime fan-out is per notification-service replica (hub limitation above).
- Location is reserved in the projection but no producer reports it yet (tracking projection still
  serves location).

## Verification

`go build ./...` and `go vet ./...` are clean in every touched module. Full suites were run with
`go test -p 1 -count=1 ./...` against disposable databases on `127.0.0.1:55432` (never 5432):

| Module | Test DB | Result |
|---|---|---|
| fleet-partner-service | `fleet_test_x4` (after `go run ./cmd/test-migrate`) | 107/107 packages PASS. The first full run hit the default 10-minute `go test` timeout in `internal/integration`, with two DB-connect timeouts while five other suites ran in parallel. A rerun of that package alone with `-timeout 90m` passed in 683s. |
| shared/go | `x4_shared_test` (`FLEETEVENTS_TEST_DATABASE_URL`, `OUTBOX_TEST_DATABASE_URL`) | All PASS. One run of `outbox.TestHTTPPublisherSignsAndTreatsConflictAsDelivered` hit its 1s HTTP client timeout under the same parallel load. That package is untouched, and it passed three of three reruns. |
| driver-hauling-service | `x4_hauling_full_test` (fresh, empty) | 38/38 packages PASS |
| driver-dispatch-delivery-service | `x4_dispatch_test` (`cmd/test-migrate`, every `DISPATCH_*` / `TEST_DATABASE_URL`), `x4_dispatch_verification_event_test` | 43/43 packages PASS |
| driver-taxi-service | `x4_taxi_test` (`TAXI_TEST_DATABASE_URL`) | 45/45 packages PASS |
| verification-compliance-service | `x4_verification_test` | 8/8 packages PASS |
| notification-service | `x4_notification_test` | 12 of 13 packages PASS. My new test reused fixed publish keys on a persistent DB; that is fixed (`b299908a`) and the package passes. `campaigns/usecases.TestConsentWithdrawnAfterPlanningIsSuppressedAtSend` fails, and it fails identically on the base commit `3c966170`, so it predates this work and is not caused by X4. |

New tests:
- shared: `TestNormalizeVerificationState`, `TestPlatformOutboxContiguousVersionsDedupeAndRelay`
- fleet: `TestX4PlatformAvailabilityProjectionAndUnknownSubjects`, `TestX4RealtimeAudienceRegistrationAndPublication`, `TestX4RealtimeAudiencesNeedDeliveryAndNotificationClient`. The W7 platform-events test was updated to seed a membership. The migration tip test was updated for `000142` and `000143`.
- hauling: `TestX4AvailabilityAndApprovalEmitPlatformEvents`, `TestX4MembershipAndOrganizationRestrictionsReachTheMarketplace`, `TestMatch_OrganizationRestrictedProviderNotDispatched`
- dispatch: `TestAvailabilityStateMapping`, `TestX4DispatchEmitsPlatformEvents`
- taxi: `TestPlatformAvailabilityStateMapping`, `TestX4TransitionsEmitPlatformEvents`
- verification: `TestX4DecisionsRecordFleetPlatformEvents`
- notification: `TestNormalizeMembersRejectsDotsAndDedupes`, `TestRegisterUpdateRemovePublish`, `TestRoutesRequireAnAllowlistedSignedCaller`

`-race` was not run (no C compiler on this host).

## Merge notes for the coordinator

- Fleet migrations `000142` and `000143` are numbered per the brief. Renumber them at merge and update the two marker lines and the tip in `internal/section30contract/onboarding_migration_test.go`.
- Shared files touched: `services/fleet-partner-service/internal/config/config.go` (X4 block at the end of `Config` and of the `Load()` literal, plus one validation rule), `internal/app/wiring.go` (token route), `internal/app/event_delivery.go`, `internal/events/delivery_worker.go`, `.env.example`, and ADR-015.
- The migration numbers in other services were the next free ones on staging and may collide with other streams: hauling `038`, dispatch `000082`, taxi `033`, verification `000007`, notification `014`.
- No new Section 61 event names were added, so neither the catalogue nor the AsyncAPI was regenerated.
