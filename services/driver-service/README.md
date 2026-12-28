# driver-service

The taxi, dispatch (bike delivery) and hauling driver backends, in one Go
module and, when wanted, one process, plus the driver account that lets one
person sign in once and work in several modes.

| Folder | Was | Own port when run alone |
|---|---|---|
| `taxi/` | `driver-taxi-service` | 8102 |
| `dispatch/` | `driver-dispatch-delivery-service` | 8103 |
| `hauling/` | `driver-hauling-service` | 8104 |
| `driver/` | new: the driver account (one sign-in, links to mode accounts) | combined only |
| `cmd/` | new: all of them together | 8117 |
| `internal/modhost/` | new: runs the modes together | |
| `internal/driverlink/` | new: what the modes and the driver account share | |

Each mode folder is complete: its own `internal/`, `migrations/`, `seeds/`,
`docs/`, `.env` and `cmd/`. Go's internal rule keeps one mode from importing
another mode's packages.

## Run

```bash
# One mode, exactly as before
cd services/driver-service/taxi && go run ./cmd

# All three in one process (from services/driver-service)
cd services/driver-service && go run ./cmd
```

The combined command loads `.env` here, then each mode's `<mode>/.env`.

| Setting | Default | Meaning |
|---|---|---|
| `DRIVER_HTTP_ADDR` | `:8117` | the one port for every mode |
| `DRIVER_MODES` | `taxi,dispatch,hauling,driver` | which modes to run |
| `DRIVER_LEGACY_LISTENERS` | off | keep old ports open, e.g. `taxi=:8102,dispatch=:8103,hauling=:8104` |
| `TAXI_MIGRATIONS_DIR`, `HAULING_MIGRATIONS_DIR` | `taxi/migrations`, `hauling/migrations` | where those modes read migrations |

Every mode keeps its own settings (`TAXI_*`, `DISPATCH_*`, `HAULING_*`).
Six settings the modes used to read under the same unprefixed name are read
from a prefixed copy first, so the modes can hold different values in one
process: `HANDOVER_CODE_SECRET`, `FLEET_PARTNER_SERVICE_URL`,
`FLEET_PARTNER_SERVICE_SECRET`, `FLEET_PARTNER_SERVICE_CALLER`,
`FLEET_PARTNER_SERVICE_TIMEOUT_SECONDS` and
`PROVIDER_ORGANIZATION_MODE_ENABLED` (for example
`TAXI_FLEET_PARTNER_SERVICE_SECRET`). Run alone, a mode still reads the
unprefixed name.

## Database

The modes can share one database, `driver_service`, with one schema each:
`taxi`, `dispatch` and `hauling`, plus `driver` for the driver account. A mode's SQL uses plain table names, so the
schema named in its database URL decides whose tables it reads and writes:

```
TAXI_DATABASE_URL=postgres://.../driver_service?sslmode=disable&options=-c%20search_path%3Dtaxi%2Cpublic
```

`.env.example` has all three. `public` holds only the pgcrypto extension,
which belongs to the whole database and is shared. The combined command refuses
to start if two modes would land in the same schema of the same database,
because several modes have tables with the same names (`verification_*`,
`custody_*`, `referral_outbox`, ...).

Run alone, a mode still defaults to its old database of its own.

```bash
# Fresh local database (Postgres on 5452):
bash scripts/bootstrap_services/driver-local-bootstrap.sh

# Or bring over the data in the three old local databases first, then bootstrap:
bash scripts/driver-merge/move-into-schemas.sh
bash scripts/bootstrap_services/driver-local-bootstrap.sh
```

The move script only reads the old databases. It copies each one into its
schema in a single transaction, checks every table's row count, and is safe to
re-run (an already-moved schema is checked, not copied again).

Migrations are tracked per schema: `taxi.taxi_schema_migrations`,
`hauling.hauling_schema_migrations`, `driver.driver_schema_migrations` (the
trackers the Go runners use, so `TAXI_MIGRATION=true` agrees with the
bootstrap) and `dispatch.local_schema_migrations`.

### Shared tables (`platform`)

Some tables come from shared Go packages and exist in every mode: the referral
outbox (`shared/go/outbox`), customer movement (`shared/go/events`) and
verification intake (`shared/go/verificationintake`). In the combined database
each of these is one table in schema `platform`, with a `service_line` column
(`taxi`, `dispatch` or `hauling`):

| Table | Modes |
|---|---|
| `referral_outbox` | taxi, dispatch, hauling |
| `verification_decision_inbox`, `verification_notice_outbox`, `verification_intake_outbox`, `verification_subject_decisions` | taxi, dispatch, hauling |
| `customer_movement_emissions`, `customer_movement_outbox` | dispatch, hauling (taxi sends movement through `taxi_outbox`) |

The modes' code is unchanged. In each mode schema the old name is now a view
showing that mode's rows only, and Postgres writes through it: inserts, updates,
`ON CONFLICT` and `FOR UPDATE SKIP LOCKED` behave as before. A write that would
land in another mode's rows is refused (`WITH CHECK OPTION`).

Unique keys gained `service_line`, so the modes cannot collide, except the two
that code names in `ON CONFLICT (...)`, which already tell the modes apart:
`customer_movement_emissions (authority, source_ref)` and
`verification_subject_decisions (subject_type, subject_id)`.

The move runs once, after the modes' own migrations: `DRIVER_PLATFORM_MIGRATION=true`
on the combined command (it refuses unless all three modes share one database,
one schema each), or the bootstrap script. It is tracked in
`platform.platform_schema_migrations`. Each mode's old table stays as
`<table>__premerge` and refuses writes, so a late writer fails loudly instead of
losing rows; a later migration drops them. `platform/migrations/*.down.sql` gives
each mode its own tables back with every row, including rows written after the
move.

Changes to these tables now go in `platform/migrations`, never in a mode's
migrations, which would find a view. `TestModeMigrationsLeavePlatformTablesAlone`
enforces this.

Not moved, on purpose:

- `custody_*`, `admin_owner_*`, `admin_booking_cancellations` and
  `analytics_supply_roster_*` / `analytics_coverage_publications`: each mode is
  a separate authority to the services that read these (vendor, admin
  back office, analytics), with its own triggers and keys, so one table gains
  little. `analytics_supply_roster_runs` is keyed by its time bucket alone and
  `admin_owner_policy_revisions` by policy id alone, and the shared code names
  those keys in `ON CONFLICT`, so merging them would need code changes.
- `commerce_delivery_quotes`, `commerce_missions`, `booking_reviews`,
  `booking_events`: the modes' copies differ; they are mode domain tables.
- `provider_sessions`: the old mode apps still sign in with it. Driver sessions
  live in `driver.*`.

Tests: `DRIVER_TEST_DATABASE_URL=... go test ./platform` builds a fresh database
with every mode migrated, moves the tables and checks rows, keys, column shapes,
the shared packages' own code through the views, and the undo.

## Routing

All existing paths are unchanged:

- `/api/v1/taxi/...` and `/internal/taxi/...` go to taxi.
- `/api/v1/hauling/...` and `/internal/hauling/...` go to hauling.
- `/api/v1/driver/...` and `/internal/driver/...` go to the driver account.
- Everything else (`/api/v1/provider/...`, `/api/v1/customer/dispatch/...`,
  `/api/v1/internal/...`, `/internal/dispatch/...`, `/ws/provider/:id`) goes
  to dispatch.

The host refuses to start if a mode registers a route that another mode owns.
`/health` lists the modes and `/ready` asks each mode's own `/ready`. Fleet's
event route (`POST /internal/fleet-events/v1/events`) is registered by every
mode; a delivery goes to each mode that registered it, a mode that refuses
its signature is skipped, and a retryable failure wins so Fleet redelivers.

Each mode still signs to other services as its old service name, so no other
service's trust settings change.

## Driver accounts

A driver account is one person: one phone number (or email), one sign-in, and
links to their account in each mode they work in. The mode accounts are not
changed; each mode keeps its own profile, vehicles, documents and onboarding.

Routes, under `/api/v1/driver`:

| Route | What it does |
|---|---|
| `POST /auth/start` | send a sign-in code to `phone` or `email` |
| `POST /auth/verify` | check the code; creates the account on first sign-in |
| `POST /auth/refresh` | rotate the session (the old access and refresh tokens stop working) |
| `POST /auth/logout` | end the session |
| `GET /me` | the driver, their modes, and the modes they can join |
| `GET /enrollments` | their modes, with whether each is online now |
| `POST /enrollments` | join a mode: `{"service_line": "taxi" \| "dispatch" \| "hauling"}` |
| `POST /modes/:line/session` | a mode's own token, for other services that only know mode tokens (wallet, support, notifications) |

The access token has role `driver` and service `driver`.

**Using a mode with the driver token.** Send the driver token to any existing
mode route, in the `Authorization` header or in `?token=` (websockets). The
host swaps it for a token that mode issued itself before the mode sees the
request, so no mode code checks driver tokens. The mode account comes from the
driver's links, never from the request. A mode the driver has not joined
answers `403 not_enrolled`. Old mode tokens keep working unchanged.

Each swap is backed by a session row in that mode's own session table
(user agent `driver-account`, with a refresh token nobody holds), because mode
chat checks that the session exists. Refresh and sign-out revoke those rows.

**One mode online at a time.** Going online in a mode is refused with
`409 online_in_other_mode` while the driver is online, or has a job in
progress, in another mode. The check holds a per-driver database lock until
the mode has written its own online state, so two modes cannot both pass at
once. A mode that brings an account back online by itself (a heartbeat after
its status lapsed) checks the same rule. Accounts not linked to a driver, and
a mode run on its own, are not checked.

**Linking.** At sign-in, every mode account with the same phone number (or
email, for an email sign-in) is linked. `DRIVER_LINK_BACKFILL=true` links
every existing mode account once at start-up, by phone first and email when
there is no phone; it is safe to leave on. An account linked to another
driver, or a second account in one mode, is not linked; it is recorded in
`driver.driver_link_conflicts` for an operator. Links are never edited. Each
link adds an `identity.driver.linked.v1` event to `driver.driver_outbox`,
relayed when `DRIVER_EVENTS_URL` and `DRIVER_EVENTS_SECRET` are set. The
event goes to payment-wallet-service (`DRIVER_EVENTS_URL` is its bare origin;
the secret matches its `PAYMENT_WALLET_DRIVER_EVENTS_SECRET`), which combines
the linked mode wallets into one driver balance. Its `provider_type` is the
key the wallet uses for the mode account: `taxi`, `dispatch` or
`truck_provider` (haulage).

**Joining a mode** creates that mode's account for the driver's phone number
(or email) exactly as that mode's own sign-in would, then hands over to that
mode's onboarding. Only the phone number and email are carried across; name
and photo are not. Dispatch accounts need a phone number, so an email-only
driver cannot join dispatch yet.

Settings (`DRIVER_*`, see `.env.example`):

| Setting | Default | Meaning |
|---|---|---|
| `DRIVER_DATABASE_URL` | local `driver_service`, schema `driver` | where the driver account lives |
| `DRIVER_MIGRATION` | off | apply `driver/migrations` at start-up |
| `DRIVER_ACCESS_TOKEN_SECRET`, `DRIVER_REFRESH_TOKEN_SECRET`, `DRIVER_OTP_SECRET` | development values | required, and different from each other, in production |
| `DRIVER_ACCESS_TOKEN_TTL_SECONDS`, `DRIVER_REFRESH_TOKEN_TTL_SECONDS` | 900, 30 days | token lifetimes |
| `DRIVER_OTP_TTL_SECONDS`, `DRIVER_OTP_MAX_ATTEMPTS`, `DRIVER_OTP_RATE_WINDOW_SECONDS`, `DRIVER_OTP_MAX_REQUESTS` | 300, 5, 600, 5 | sign-in code limits |
| `DRIVER_OTP_DEBUG` | off | return the code in the response; refused in production |
| `DRIVER_TEST_LOGIN_PHONES`, `DRIVER_TEST_LOGIN_CODE` | unset | fixed codes for reserved test numbers |
| `DRIVER_NOTIFICATION_URL`, `DRIVER_NOTIFICATION_SECRET` | unset | send email codes through notification-service |
| `DRIVER_LINK_BACKFILL` | off | link existing mode accounts at start-up |
| `DRIVER_EVENTS_URL`, `DRIVER_EVENTS_SECRET` | unset | relay link events (set both or neither) |

Phone codes are not sent yet; the platform has no SMS channel. Use
`DRIVER_OTP_DEBUG` or test numbers locally.

Tests: `DRIVER_TEST_DATABASE_URL` (a database whose name contains `test`)
runs the driver account's database tests, each in its own throwaway schema.

## Deploying

Until the combined service replaces them, the three modes deploy under their
old service keys (`driver-taxi-service`, `driver-dispatch-delivery-service`,
`driver-hauling-service`). `deploy/platform/bin/build-args.sh` gives
`services/Dockerfile` the folder, module and command for each.
`deploy/platform/bin/changed-services.py` picks a mode when its own folder,
`go.mod`/`go.sum` or a package of `internal/` that its command imports changes.

The combined service has its own image (`services/driver-service/Dockerfile`,
built by the **Build driver-service image (no deploy)** workflow) and compose
file (`deploy/platform/compose/driver-service.yml`). On staging it takes over
the three old container names and ports, so no caller changes, while each mode
keeps its own database and Redis. Its settings are `driver.env` plus
`modes.env`, which `deploy/platform/settings/driver-service.sh` rebuilds from
the three old settings files (`deploy/platform/bin/driver-service-env.py`).
`deploy-service.sh` refuses it, because it runs Dispatch: the first start, and
for now every update, follow `docs/driver-merge-cutover.md`. Read that page
before touching staging.
