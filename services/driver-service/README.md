# driver-service

The taxi, dispatch (bike delivery) and hauling driver backends, in one Go
module and, when wanted, one process.

| Folder | Was | Own port when run alone |
|---|---|---|
| `taxi/` | `driver-taxi-service` | 8102 |
| `dispatch/` | `driver-dispatch-delivery-service` | 8103 |
| `hauling/` | `driver-hauling-service` | 8104 |
| `cmd/` | new: all three together | 8116 |
| `internal/modhost/` | new: runs the modes together | |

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
| `DRIVER_HTTP_ADDR` | `:8116` | the one port for every mode |
| `DRIVER_MODES` | `taxi,dispatch,hauling` | which modes to run |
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
`taxi`, `dispatch` and `hauling`. A mode's SQL uses plain table names, so the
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
`hauling.hauling_schema_migrations` (the trackers the Go runners use, so
`TAXI_MIGRATION=true` agrees with the bootstrap) and
`dispatch.local_schema_migrations`.

## Routing

All existing paths are unchanged:

- `/api/v1/taxi/...` and `/internal/taxi/...` go to taxi.
- `/api/v1/hauling/...` and `/internal/hauling/...` go to hauling.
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

## Deploying

Until the combined service replaces them, the three modes deploy under their
old service keys (`driver-taxi-service`, `driver-dispatch-delivery-service`,
`driver-hauling-service`). `deploy/platform/bin/build-args.sh` gives
`services/Dockerfile` the folder, module and command for each.
