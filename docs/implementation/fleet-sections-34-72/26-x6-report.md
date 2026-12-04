# X6 report: last producer gaps (60-2) and the marketplace command read-back

Branch `fleet-close-x6`, based on staging `7e47b595` (contains X1-X5). Fleet test DB `fleet_test_x6`; other
modules used their own databases on `127.0.0.1:55432` (see Verification). No Fleet migration, no new config,
no new Section 61 event name, no ADR.

All four items reuse what X4 and X5 added: the shared `fleetevents.PlatformOutbox` producer (contiguous versions,
same-state de-dupe, transactional outbox) and Fleet's durable job queue.

## Items

| # | Item | Status | Where |
|---|---|---|---|
| 1 | Taxi `ReopenForRecovery` writes availability with raw SQL, emits nothing | Closed | driver-taxi-service |
| 2 | Dispatch bulk `SuspendAllBikesForProvider` emits no `vehicle.verification.changed` | Closed | driver-dispatch-delivery-service |
| 3 | Hauling profile submission (PENDING) not emitted | Closed | driver-hauling-service |
| 4 | Fleet `ReconcileCommands` (marketplace inline-call read-back) never scheduled | Closed | fleet-partner-service |
| 5 | Availability projection `location` from a producer | Left empty, reason below | none |

### 1. Taxi scheduled-risk recovery

`ReopenForRecovery` now locks the provider's operational-state row only while it is still bound to the booking
(`provider_id AND booking_id ... FOR UPDATE`, as before) and calls `PostgresOperationalStateRepository.Transition`
to OFFLINE with reason `scheduled_risk_recovery`, passing the reopen transaction. That is the path every other
operational-state change takes, so the change now also writes the history row and, when the producer is wired,
`provider.availability.changed` (OFFLINE) for each ACTIVE organization link, all in the same transaction as the
booking reopen. The booking repository gets the producer-wired repository through `WithOperationalStates`
(`cmd/main.go`). Without it, it uses a silent repository that writes the same rows.

Differences from the old statement: a history row is now written (it was missing). `goods_mission_id` is cleared, which
`Transition` always does. A passenger booking-bound state does not carry one.

### 2. Dispatch bulk bike suspension

`SuspendAllBikesForProvider` used to read, update and audit in separate statements and ignored audit errors. It
now runs in one transaction. One `UPDATE ... FROM (SELECT ... FOR UPDATE)` suspends the unsuspended bikes and
returns each bike's previous status. Each bike gets its audit row and one `vehicle.verification.changed`
(SUSPENDED, reason `PROVIDER_SUSPENDED`) through the existing `fleetplatform.EmitVehicle`. Bikes that were
already suspended are untouched and emit nothing. A repeat call emits nothing. The subscriber already uses the
producer-wired repository (`router.go`), so no wiring changed.

### 3. Hauling profile submission

`PostgresProfileRepository.WithPlatformEvents` is new. When it is set and the request submits for verification,
`UpdateProfile` runs in a transaction. It locks the provider row and reads the prior `onboarding_status`. If the
update moves the provider from `profile_required` to `pending_verification`, it records
`provider.verification.changed` (PENDING, reason `PROFILE_SUBMITTED`) for the provider's ACTIVE organization links
through `EmitForLinkedOrganizations`. Plain edits, re-submissions, unlinked providers and a repository without
the producer behave exactly as before (single statement). It is wired in `cmd/main.go` with the same
`platformEvents` producer as approval and availability (still behind `HAULING_FLEET_PLATFORM_EVENTS_ENABLED`).

### 4. Fleet marketplace command read-back scheduling

- New durable job type `MARKETPLACE_COMMAND_RECONCILE` (`internal/app/marketplace_command_reconcile.go`).
  `StartMarketplaceCommandReconciliation` registers the handler on the job worker and enqueues one job per
  interval bucket (the dedupe key `marketplace-command-reconcile:<bucket>`, so every process ticking in the same
  bucket shares one job). The handler calls `ReconcileCommandsLeased` and counts
  `fleet_partner_marketplace_commands_reconciled_total`. The existing
  `fleet_partner_source_reconciliation_backlog` gauge stays.
- The job queue provides the lease, retries, dead-lettering, per-job-type pause
  (`fleet_partner_job_type_controls`) and the job metrics.
- Gates reuse existing configuration. The job runs only with `FLEET_MARKETPLACE_RECONCILIATION_ENABLED` (the
  marketplace read-back flag), using its interval, batch size and lease. It stops under
  `FLEET_INTEGRATIONS_KILL_SWITCH`, because every pass calls source services.
- Started in both places other reconcilers run: `cmd/main.go` (in-process, under `FLEET_PARTNER_WORKER_ENABLED`,
  next to the data-retention job) and `cmd/worker/main.go` (before the job worker starts claiming).
- `CommandRepository.ClaimDue` now takes a lease. The claim is one `UPDATE ... WHERE id IN (SELECT ... FOR
  UPDATE SKIP LOCKED) RETURNING`, which pushes `next_attempt_at` forward by the lease. A second reconciler cannot
  read back the same command while the first one works on it. Every recorded outcome replaces that lease.
  Before, the claim only held row locks for its own short transaction, so two processes could read back the same
  command. Fresh PENDING/SUBMITTED commands (younger than the lease) are no longer claimed: they are inline calls
  that may still be in flight, and reading one back before it lands could record REJECTED for a trip that is
  being created. A crashed inline call is picked up once it is older than the lease. `ReconcileCommands(ctx,
  limit)` keeps its signature (repository default lease, 2 minutes).

### 5. Location in the availability projection (left empty)

No producer has coordinates at the moment it reports a state change:
- dispatch `SetOnline` / `SetOffline` / `SetBusy` take only a timestamp;
- hauling `SetAuthorityState` takes state, shift and reason. Coordinates arrive only with the heartbeat, which
  goes to Redis, and the heartbeat re-marks AVAILABLE, so the producer de-dupes it;
- taxi `Transition` takes no coordinates.

The shared event payload (`fleetevents.PlatformEventData`) has no location field either, and Fleet's typed
payload rejects unknown fields. Filling the column would mean adding coordinates to state-change calls that do
not carry them, or emitting on heartbeats, which the task rules out. The `location` column stays NULL. Live
location keeps coming from Fleet's tracking projection. No code changed.

## Changes outside fleet-partner-service

| Module | File | Change | Why | Compatibility |
|---|---|---|---|---|
| driver-taxi-service | `internal/features/booking/repositories/scheduled_risk.go` | Recovery takes the provider OFFLINE through `Transition` in the reopen tx (history row + platform event) | Item 1 | Same compare-and-set guard; without a producer no event, same state row plus a history row |
| driver-taxi-service | `internal/features/booking/repositories/postgres_booking_repository.go` | `WithOperationalStates` setter and field | Item 1 | Optional; default is a silent repository |
| driver-taxi-service | `cmd/main.go` | Booking repository gets the producer-wired operational-state repository | Item 1 | Producer still behind `TAXI_FLEET_PLATFORM_EVENTS_ENABLED` |
| driver-dispatch-delivery-service | `internal/features/vehicle/repository.go` | `SuspendAllBikesForProvider` is one transaction (lock, update, audit, one event per changed bike) | Item 2 | Same rows changed. An audit insert failure now rolls the suspension back instead of being ignored. Producer behind `DISPATCH_FLEET_PLATFORM_EVENTS_ENABLED` |
| driver-hauling-service | `internal/features/provider_profile/repositories/postgres_profile_repository.go` | `WithPlatformEvents`; a submission moving to `pending_verification` emits PENDING in its tx | Item 3 | No producer or no submission = same single statement |
| driver-hauling-service | `cmd/main.go` | `profileRepo.WithPlatformEvents(platformEvents)` | Item 3 | Producer behind `HAULING_FLEET_PLATFORM_EVENTS_ENABLED` |

No migration in any module. No shared package changed.

## Fleet changes

- `internal/app/marketplace_command_reconcile.go` (new): job type, register, enqueue, start.
- `cmd/main.go`, `cmd/worker/main.go`: start it.
- `features/marketplace/repositories/trips_commands.go`: `ClaimDue(ctx, q, limit, lease)` leases and skips
  in-flight commands. `usecases/repository_ports.go`: port signature. `usecases/execution.go`:
  `ReconcileCommandsLeased`.

## Verification

Full suites with `go test -p 1 -count=1 ./...`, each module with its own database on `127.0.0.1:55432`:

| Module | Test DB | Result |
|---|---|---|
| driver-taxi-service | `x6_taxi_test` (`TAXI_TEST_DATABASE_URL`) | 44 of 45 packages PASS. `provider_availability/repositories` fails only on `TestOperationalState_ListHistoryReturnsOnlyRowsInHalfOpenWindow`, the clock-resolution flake CLAUDE.md already lists as pre-existing. That code is untouched, and the package passed 2 of 3 reruns. |
| driver-dispatch-delivery-service | `x6_dispatch_test` (`cmd/test-migrate`, every `DISPATCH_*` / `TEST_DATABASE_URL`), `x6_dispatch_verification_event_test` (dedicated: that test drops its schema) | All packages PASS |
| driver-hauling-service | `x6_hauling_full_test` (fresh, empty) | All packages PASS |
| fleet-partner-service | `fleet_test_x6` (after `go run ./cmd/test-migrate`) | First full run: 102 PASS, 8 FAIL. The failures were the host, not the code: other streams' suites ran at the same time, Windows reported "the paging file is too small" (three packages failed to compile) and the shared Postgres on 55432 crashed into recovery mode (connect timeouts in `managedmembers/usecases` and 33 `internal/integration` tests). Every failed package and test was rerun on an idle host and passes, except the two below. |

**Two pre-existing Fleet failures (not caused by X6, not fixed here):**
`TestSection66_COMP002_VerificationRevocationRestrictsAndWithdrawsWork` ("revocation outcome = IGNORED") and
`TestSection66_EVT004_BackfilledEventUpdatesProjectionWithoutLiveAlert` ("backfilled inbound = IGNORED"). Both
fail the same way on the base commit `7e47b595` without any X6 change; verified in a detached worktree against
the same database. Both ingest a platform event and expect `PROCESSED`. Since X4, the platform-events ingest
answers `IGNORED` when the subject is not a Fleet-managed provider or vehicle. These X5 Section 66 tests appear
not to seed what the X4 subject resolution looks for. It is a merge interaction between X4 and X5, outside X6's
scope, and needs either the test fixtures or the resolution rule adjusted.

New tests:
- taxi `TestX6ReopenForRecoveryEmitsAvailability`: ONLINE then OFFLINE/`scheduled_risk_recovery` for the linked
  organization, one history row, the state row released, and a losing second reopen emits nothing.
- dispatch `TestX6BulkBikeSuspensionEmitsPerBike`: one SUSPENDED event and one audit row per changed bike; an
  already-suspended bike and a repeat call record nothing.
- hauling `TestX6ProfileSubmissionEmitsPendingVerification`: one PENDING for the linked provider; a plain edit,
  a re-submission and an unlinked provider record nothing.
- fleet `TestX6MarketplaceCommandReadBackIsScheduledAndResolvesOnce`: a paused job type does not run. One bucket
  enqueued twice is one job. A stuck UNKNOWN_OUTCOME execution command is read back once with its idempotency key
  and becomes CONFIRMED with the trip id, and later passes do not read it again. A claimed command cannot be
  claimed again within its lease. A fresh PENDING command is not claimed.

`-race` was not run (no C compiler on this host).

## Merge notes

- No Fleet migration, so the migration tip test is unchanged. No new event name, so the catalogue and AsyncAPI
  are unchanged. No config field added.
- Shared Fleet files touched: `cmd/main.go`, `cmd/worker/main.go` (one start call each).
- `CommandRepository.ClaimDue` changed signature (one caller, `ReconcileCommandsLeased`). Any other stream that
  calls it must pass a lease.
- The gap in `24-x4-report.md` "Known limits" and the `ReconcileCommands` item in `25-x5-report.md` "Still open"
  are closed by this report. The Taxi Goods offer/transition SQL stays uninstrumented as X4 recorded: those writes
  stay within ONLINE, so no event is lost.
