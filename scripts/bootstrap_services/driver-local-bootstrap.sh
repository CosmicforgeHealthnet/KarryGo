#!/usr/bin/env bash
set -euo pipefail

# Local database for driver-service: ONE Postgres database, driver_service,
# with one schema per driver mode (taxi, dispatch, hauling). Each mode's
# connection names its own schema in the URL, so the modes' SQL is unchanged
# and tables the modes share by name (verification_*, custody_*, ...) never
# collide. Schema "driver" holds the driver account (one sign-in across the
# modes, and the links to each mode account).
#
# Idempotent: re-running applies only what is missing. Each migration file
# runs once:
#   taxi, hauling, driver
#                  once per file, tracked in <schema>.<schema>_schema_migrations
#                  (the same tracker the Go migration runner uses)
#   dispatch       once per file, tracked in dispatch.local_schema_migrations
#                  (golang-migrate files are not all re-run-safe)
#
# To bring data over from the three old databases instead of starting fresh,
# run scripts/driver-merge/move-into-schemas.sh BEFORE this script.
#
# Redis stays as it was: each mode keeps its own Redis port.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=scripts/bootstrap_services/_common.sh
source "$(dirname "${BASH_SOURCE[0]}")/_common.sh"

LOG_LABEL="driver-local"
LOG_COLOR="1;32"

PG_PORT="${PG_PORT:-5452}"
PG_DATA_DIR="${PG_DATA_DIR:-$KARRYGO_DATA_DIR/postgres-driver}"

ROLE_NAME="cosmicforge_logistics"
ROLE_PASSWORD="cosmicforge_logistics"
DB_NAME="driver_service"
SERVICE_DIR="$ROOT_DIR/services/driver-service"

# mode:redis-port
MODES=(taxi:6381 dispatch:6382 hauling:6383)

base_dsn() {
  printf 'postgres://%s:%s@localhost:%s/%s?sslmode=disable' "$ROLE_NAME" "$ROLE_PASSWORD" "$PG_PORT" "$DB_NAME"
}

# The connection string a mode uses: its own schema first, then public (where
# the shared pgcrypto extension lives).
mode_dsn() {
  printf '%s&options=-c%%20search_path%%3D%s%%2Cpublic' "$(base_dsn)" "$1"
}

start_mode_redis() {
  local spec mode port
  for spec in "${MODES[@]}"; do
    mode="${spec%%:*}"
    port="${spec#*:}"
    REDIS_PORT="$port" REDIS_DATA_DIR="$KARRYGO_DATA_DIR/redis-${port}" start_redis
  done
}

ensure_role_and_db() {
  log "ensuring role and database exist"
  if ! "$PSQL_BIN" -p "$PG_PORT" -d template1 -tAc "SELECT 1 FROM pg_roles WHERE rolname = '${ROLE_NAME}'" | grep -q 1; then
    log "creating role ${ROLE_NAME}"
    "$PSQL_BIN" -p "$PG_PORT" -d template1 -v ON_ERROR_STOP=1 -c "CREATE ROLE ${ROLE_NAME} LOGIN PASSWORD '${ROLE_PASSWORD}' CREATEDB;"
  else
    log "role ${ROLE_NAME} already exists"
  fi

  if ! "$PSQL_BIN" -p "$PG_PORT" -d template1 -tAc "SELECT 1 FROM pg_database WHERE datname = '${DB_NAME}'" | grep -q 1; then
    log "creating database ${DB_NAME}"
    "$CREATEDB_BIN" -p "$PG_PORT" -O "$ROLE_NAME" "$DB_NAME"
  else
    log "database ${DB_NAME} already exists"
  fi
}

ensure_schemas() {
  log "ensuring schemas taxi, dispatch, hauling, driver and the shared pgcrypto extension"
  # Extensions belong to the whole database, so pgcrypto is created once, in
  # public. Dispatch's own "CREATE EXTENSION IF NOT EXISTS pgcrypto" then does
  # nothing instead of creating a second copy inside its schema.
  "$PSQL_BIN" "$(base_dsn)" -v ON_ERROR_STOP=1 -q <<SQL
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;
CREATE SCHEMA IF NOT EXISTS taxi AUTHORIZATION ${ROLE_NAME};
CREATE SCHEMA IF NOT EXISTS dispatch AUTHORIZATION ${ROLE_NAME};
CREATE SCHEMA IF NOT EXISTS hauling AUTHORIZATION ${ROLE_NAME};
CREATE SCHEMA IF NOT EXISTS driver AUTHORIZATION ${ROLE_NAME};
SQL
}

# taxi and hauling: each file once, in its own transaction together with its
# row in <mode>_schema_migrations -- the same tracker and file selection the
# mode's internal/database/migrate.go uses, so running the service with
# <MODE>_MIGRATION=true afterwards agrees with this script.
#
# Data moved in from an old database (scripts/driver-merge) arrives with an
# incomplete tracker: the old bootstraps re-ran every file instead of tracking
# them. Such a schema is adopted once the old way -- every file re-run, the
# expected "already exists" errors tolerated -- and then fully recorded. The
# schema's comment marks it as tracked from then on.
TRACKED_MARK="driver-local-bootstrap: migrations tracked"

apply_tracked_migrations() {
  local mode="$1"
  local dsn tracker migration name state
  dsn="$(mode_dsn "$mode")"
  tracker="${mode}_schema_migrations"

  state="$("$PSQL_BIN" "$dsn" -tAc "SELECT CASE WHEN obj_description('${mode}'::regnamespace, 'pg_namespace') = '${TRACKED_MARK}' THEN 'tracked' WHEN EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema = '${mode}' AND table_name <> '${tracker}') THEN 'adopt' ELSE 'fresh' END")"

  "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -c \
    "CREATE TABLE IF NOT EXISTS ${tracker} (name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now());"

  if [ "$state" = "adopt" ]; then
    log "adopting existing ${mode} data: re-running every migration once (\"already exists\" errors are expected)"
    while IFS= read -r migration; do
      "$PSQL_BIN" "$dsn" -q -f "$migration" >/dev/null 2>&1 || true
      name="$(basename "$migration")"
      "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -c \
        "INSERT INTO ${tracker} (name) VALUES ('${name}') ON CONFLICT DO NOTHING;"
    done < <(list_migrations "$SERVICE_DIR/${mode}/migrations")
  else
    log "applying ${mode} migrations into schema ${mode}"
    while IFS= read -r migration; do
      name="$(basename "$migration")"
      if "$PSQL_BIN" "$dsn" -tAc "SELECT 1 FROM ${tracker} WHERE name = '${name}'" | grep -q 1; then
        continue
      fi
      log "  -> ${mode}/${name}"
      "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -1 -f "$migration" \
        -c "INSERT INTO ${tracker} (name) VALUES ('${name}');"
    done < <(list_migrations "$SERVICE_DIR/${mode}/migrations")
  fi

  "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -c "COMMENT ON SCHEMA ${mode} IS '${TRACKED_MARK}';"
}

apply_dispatch_migrations() {
  local dsn file name
  dsn="$(mode_dsn dispatch)"
  log "applying dispatch migrations into schema dispatch"

  "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -c \
    "CREATE TABLE IF NOT EXISTS local_schema_migrations (filename TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now());"

  local mig_dir="$SERVICE_DIR/dispatch/migrations"
  # Legacy rider-auth files first, then the numbered .up files (same order as
  # the dispatch bootstrap).
  for file in \
    "$mig_dir"/001_dispatch_rider_auth.sql \
    "$mig_dir"/002_dispatch_rider_auth_alter.sql \
    "$mig_dir"/003_dispatch_rider_auth_signup.sql \
    "$mig_dir"/0000*.up.sql; do
    [ -f "$file" ] || continue
    name="$(basename "$file")"
    if "$PSQL_BIN" "$dsn" -tAc "SELECT 1 FROM local_schema_migrations WHERE filename = '${name}'" | grep -q 1; then
      continue
    fi
    log "  -> dispatch/${name}"
    "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -f "$file"
    "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -c \
      "INSERT INTO local_schema_migrations (filename) VALUES ('${name}') ON CONFLICT DO NOTHING;"
  done
}

seed_modes() {
  local spec mode seed
  for spec in "${MODES[@]}"; do
    mode="${spec%%:*}"
    seed="$SERVICE_DIR/${mode}/seeds/dev_seed.sql"
    if [ -f "$seed" ]; then
      log "seeding dev ${mode} drivers (idempotent)"
      "$PSQL_BIN" "$(mode_dsn "$mode")" -v ON_ERROR_STOP=1 -q -f "$seed"
    fi
  done
}

# platform: the tables the modes share (outboxes, verification intake) become
# one table each in schema platform, after the modes' own migrations created
# them. Same tracker and file selection as driver-service's platform package
# (DRIVER_PLATFORM_MIGRATION=true), so the two agree. Every statement names
# its schema, so the connection's search_path does not matter.
apply_platform_migrations() {
  local dsn migration name
  dsn="$(base_dsn)"
  "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -c "CREATE SCHEMA IF NOT EXISTS platform AUTHORIZATION ${ROLE_NAME};" \
    -c "CREATE TABLE IF NOT EXISTS platform.platform_schema_migrations (name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now());"
  log "applying platform migrations into schema platform"
  while IFS= read -r migration; do
    name="$(basename "$migration")"
    if "$PSQL_BIN" "$dsn" -tAc "SELECT 1 FROM platform.platform_schema_migrations WHERE name = '${name}'" | grep -q 1; then
      continue
    fi
    log "  -> platform/${name}"
    "$PSQL_BIN" "$dsn" -v ON_ERROR_STOP=1 -q -1 -f "$migration" \
      -c "INSERT INTO platform.platform_schema_migrations (name) VALUES ('${name}');"
  done < <(list_migrations "$SERVICE_DIR/platform/migrations")
}

# Fail loudly if anything landed in public by mistake: public should hold only
# the shared extension, never a mode's table.
check_public_is_empty() {
  local stray
  stray="$("$PSQL_BIN" "$(base_dsn)" -tAc "SELECT string_agg(c.relname, ', ') FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace LEFT JOIN pg_depend d ON d.objid = c.oid AND d.deptype = 'e' WHERE n.nspname = 'public' AND c.relkind IN ('r','p','v','m','S') AND d.objid IS NULL")"
  if [ -n "$stray" ]; then
    log "ERROR: these objects ended up in schema public instead of a mode schema: ${stray}"
    return 1
  fi
}

summary() {
  log "tables per schema:"
  "$PSQL_BIN" "$(base_dsn)" -tAc "SELECT '  ' || table_schema || ': ' || count(*) FROM information_schema.tables WHERE table_schema IN ('taxi','dispatch','hauling','driver','platform') AND table_type = 'BASE TABLE' GROUP BY table_schema ORDER BY table_schema" \
    | while IFS= read -r line; do log "$line"; done
}

main() {
  cd "$ROOT_DIR"
  start_mode_redis
  start_postgres
  ensure_role_and_db
  ensure_schemas
  apply_tracked_migrations taxi
  apply_dispatch_migrations
  apply_tracked_migrations hauling
  apply_tracked_migrations driver
  apply_platform_migrations
  seed_modes
  check_public_is_empty
  summary

  log "ready. point driver-service at it by putting these in services/driver-service/.env:"
  printf 'TAXI_DATABASE_URL=%s\n' "$(mode_dsn taxi)"
  printf 'DISPATCH_DELIVERY_DATABASE_URL=%s\n' "$(mode_dsn dispatch)"
  printf 'HAULING_DATABASE_URL=%s\n' "$(mode_dsn hauling)"
  printf 'DRIVER_DATABASE_URL=%s\n' "$(mode_dsn driver)"
  printf 'DRIVER_PLATFORM_MIGRATION=true\n'
  log "then start it with:"
  printf 'cd %s && go run ./cmd\n' "$SERVICE_DIR"
}

main "$@"
