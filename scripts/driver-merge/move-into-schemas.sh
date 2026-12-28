#!/usr/bin/env bash
set -euo pipefail

# Copies the three old driver databases into one database, one schema each:
#
#   taxi_service               -> driver_service, schema taxi
#   dispatch_delivery_service  -> driver_service, schema dispatch
#   hauling_service            -> driver_service, schema hauling
#
# The old databases are only read, never changed. For each mode:
#
#   1. pg_dump the old database.
#   2. Restore it into a scratch database on the target server and rename its
#      public schema to the mode's name. Functions that pin their own
#      search_path (dispatch_outbox_payload_is_safe) are repinned to
#      "<mode>, public" -- left alone they would look in the wrong schema.
#      Extensions (pgcrypto) are not copied: an extension belongs to the whole
#      database, and the target keeps one shared copy in public. The modes
#      call extension functions by name, which finds that copy through the
#      search_path; the script stops if anything refers to one directly.
#   3. Dump that one schema and restore it into the target in a single
#      transaction: it lands completely or not at all.
#   4. Compare every table's exact row count, and the table list, between the
#      old database and the new schema.
#
# Safe to re-run. A mode whose schema already holds tables is not copied
# again: if its tables and row counts match the old database it is reported
# as already moved, otherwise the script stops and says so. To copy a mode
# again, drop its schema first (DROP SCHEMA <mode> CASCADE).
#
# Run it on a target with no schemas yet, or with empty ones, then run
# scripts/bootstrap_services/driver-local-bootstrap.sh to bring the target up
# to the latest migrations.
#
# Settings (defaults are the local bootstrap ports):
#   SOURCE_TAXI_URL      postgres://...@localhost:5434/taxi_service
#   SOURCE_DISPATCH_URL  postgres://...@localhost:5435/dispatch_delivery_service
#   SOURCE_HAULING_URL   postgres://...@localhost:5436/hauling_service
#   TARGET_URL           postgres://...@localhost:5452/driver_service
#   MODES                which modes to move, default "taxi dispatch hauling"
#
# The target role needs CREATEDB (for the scratch database). Use the same major
# Postgres version for pg_dump/pg_restore as the servers.

CRED="cosmicforge_logistics:cosmicforge_logistics"
SOURCE_TAXI_URL="${SOURCE_TAXI_URL:-postgres://${CRED}@localhost:5434/taxi_service?sslmode=disable}"
SOURCE_DISPATCH_URL="${SOURCE_DISPATCH_URL:-postgres://${CRED}@localhost:5435/dispatch_delivery_service?sslmode=disable}"
SOURCE_HAULING_URL="${SOURCE_HAULING_URL:-postgres://${CRED}@localhost:5436/hauling_service?sslmode=disable}"
TARGET_URL="${TARGET_URL:-postgres://${CRED}@localhost:5452/driver_service?sslmode=disable}"
MODES="${MODES:-taxi dispatch hauling}"

PSQL="${PSQL_BIN:-psql}"
PG_DUMP="${PG_DUMP_BIN:-pg_dump}"
PG_RESTORE="${PG_RESTORE_BIN:-pg_restore}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/driver-merge.XXXXXX")"
SCRATCH_DB=""

log() { printf '\033[1;34m[driver-merge]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[driver-merge]\033[0m %s\n' "$*" >&2; exit 1; }

# Swap the database name in a postgres:// URL, keeping host, port and query.
with_database() {
  local url="$1" db="$2"
  local head="${url%%\?*}" query=""
  [ "$head" != "$url" ] && query="?${url#*\?}"
  printf '%s/%s%s' "${head%/*}" "$db" "$query"
}

source_url() {
  case "$1" in
    taxi) printf '%s' "$SOURCE_TAXI_URL" ;;
    dispatch) printf '%s' "$SOURCE_DISPATCH_URL" ;;
    hauling) printf '%s' "$SOURCE_HAULING_URL" ;;
    *) fail "unknown mode '$1' (expected taxi, dispatch or hauling)" ;;
  esac
}

cleanup() {
  if [ -n "$SCRATCH_DB" ]; then
    "$PSQL" "$(with_database "$TARGET_URL" postgres)" -q -c "DROP DATABASE IF EXISTS ${SCRATCH_DB}" >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# "table<TAB>rows" for every ordinary or partitioned table in a schema, sorted.
row_counts() {
  local url="$1" schema="$2"
  "$PSQL" "$url" -v ON_ERROR_STOP=1 -tA -F $'\t' <<SQL
SELECT c.relname,
       (xpath('/row/n/text()', query_to_xml(format('SELECT count(*) AS n FROM %I.%I', n.nspname, c.relname), false, true, '')))[1]::text
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = '${schema}' AND c.relkind IN ('r', 'p')
ORDER BY c.relname;
SQL
}

schema_table_count() {
  "$PSQL" "$TARGET_URL" -tAc "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = '$1' AND c.relkind IN ('r','p')"
}

# Any objects at all in the schema (tables, functions, types, sequences ...).
schema_is_empty() {
  local found
  found="$("$PSQL" "$TARGET_URL" -tAc "SELECT (SELECT count(*) FROM pg_class WHERE relnamespace = '$1'::regnamespace) + (SELECT count(*) FROM pg_proc WHERE pronamespace = '$1'::regnamespace) + (SELECT count(*) FROM pg_type WHERE typnamespace = '$1'::regnamespace AND typtype <> 'b' AND typrelid = 0)")"
  [ "$found" = "0" ]
}

verify() {
  local mode="$1" src="$2"
  local before="$WORK_DIR/${mode}.before" after="$WORK_DIR/${mode}.after"
  row_counts "$src" public >"$before"
  row_counts "$TARGET_URL" "$mode" >"$after"
  if ! diff -u "$before" "$after" >"$WORK_DIR/${mode}.diff"; then
    sed -n '1,40p' "$WORK_DIR/${mode}.diff" >&2
    return 1
  fi
  local tables rows
  tables="$(wc -l <"$before" | tr -d ' ')"
  rows="$(awk -F'\t' '{s += $2} END {print s + 0}' "$before")"
  log "  ${mode}: ${tables} tables, ${rows} rows -- every table's row count matches"
}

move_mode() {
  local mode="$1" src
  src="$(source_url "$mode")"

  "$PSQL" "$src" -tAc "SELECT 1" >/dev/null || fail "cannot reach the old ${mode} database"

  if [ "$("$PSQL" "$TARGET_URL" -tAc "SELECT count(*) FROM pg_namespace WHERE nspname = '${mode}'")" = "1" ]; then
    if [ "$(schema_table_count "$mode")" != "0" ]; then
      log "${mode}: schema already holds tables; checking it against the old database"
      verify "$mode" "$src" || fail "${mode}: schema ${mode} already holds different data. Not touching it. Drop it (DROP SCHEMA ${mode} CASCADE) to copy again."
      log "${mode}: already moved"
      return
    fi
    schema_is_empty "$mode" || fail "${mode}: schema ${mode} has no tables but other objects; drop it before moving."
    "$PSQL" "$TARGET_URL" -v ON_ERROR_STOP=1 -q -c "DROP SCHEMA ${mode}"
  fi

  log "${mode}: dumping the old database"
  "$PG_DUMP" --format=custom --no-owner --no-privileges --file="$WORK_DIR/${mode}.src.dump" "$src"

  SCRATCH_DB="driver_merge_scratch_${mode}_$$"
  local scratch_url
  scratch_url="$(with_database "$TARGET_URL" "$SCRATCH_DB")"
  log "${mode}: restoring into scratch database ${SCRATCH_DB}"
  "$PSQL" "$(with_database "$TARGET_URL" postgres)" -v ON_ERROR_STOP=1 -q -c "CREATE DATABASE ${SCRATCH_DB}"
  "$PG_RESTORE" --no-owner --no-privileges --exit-on-error --single-transaction \
    --dbname="$scratch_url" "$WORK_DIR/${mode}.src.dump"

  log "${mode}: renaming schema public to ${mode}"
  "$PSQL" "$scratch_url" -v ON_ERROR_STOP=1 -q <<SQL
ALTER SCHEMA public RENAME TO ${mode};
CREATE SCHEMA public;
DO \$\$
DECLARE
  fn record;
  direct text;
BEGIN
  -- An object holding a direct reference to an extension function (a view, a
  -- column default) would be copied pointing at a schema the target does not
  -- have. None exist today; refuse rather than copy something broken.
  SELECT string_agg(pg_describe_object(d.classid, d.objid, d.objsubid), '; ')
    INTO direct
  FROM pg_depend d
  JOIN pg_depend member ON member.classid = d.refclassid AND member.objid = d.refobjid
   AND member.refclassid = 'pg_extension'::regclass AND member.deptype = 'e'
   -- Extensions in pg_catalog (plpgsql) are untouched by the rename.
   AND member.refobjid IN (SELECT oid FROM pg_extension WHERE extnamespace <> 'pg_catalog'::regnamespace)
  WHERE d.deptype <> 'e'
    AND NOT EXISTS (SELECT 1 FROM pg_depend own WHERE own.classid = d.classid AND own.objid = d.objid
                    AND own.refclassid = 'pg_extension'::regclass AND own.deptype = 'e');
  IF direct IS NOT NULL THEN
    RAISE EXCEPTION 'these objects refer to extension functions directly and cannot be copied as they are: %', direct;
  END IF;
  -- Functions that pinned search_path to the old schema look in the mode's
  -- schema from now on.
  FOR fn IN
    SELECT p.oid::regprocedure AS signature
    FROM pg_proc p
    WHERE p.pronamespace = '${mode}'::regnamespace
      AND EXISTS (SELECT 1 FROM unnest(p.proconfig) AS setting WHERE setting LIKE 'search_path=%')
  LOOP
    EXECUTE format('ALTER FUNCTION %s SET search_path = %I, public', fn.signature, '${mode}');
  END LOOP;
END
\$\$;
SQL

  log "${mode}: copying schema ${mode} into the target"
  "$PG_DUMP" --format=custom --no-owner --no-privileges --schema="$mode" \
    --file="$WORK_DIR/${mode}.schema.dump" "$scratch_url"
  "$PSQL" "$TARGET_URL" -v ON_ERROR_STOP=1 -q -c "CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public"
  "$PG_RESTORE" --no-owner --no-privileges --exit-on-error --single-transaction \
    --dbname="$TARGET_URL" "$WORK_DIR/${mode}.schema.dump"

  "$PSQL" "$(with_database "$TARGET_URL" postgres)" -v ON_ERROR_STOP=1 -q -c "DROP DATABASE ${SCRATCH_DB}"
  SCRATCH_DB=""

  log "${mode}: checking row counts"
  verify "$mode" "$src" || fail "${mode}: row counts differ after the copy (see above)"
}

main() {
  "$PSQL" "$TARGET_URL" -tAc "SELECT 1" >/dev/null || fail "cannot reach the target database (TARGET_URL)"
  log "work files in ${WORK_DIR} (removed on exit)"
  local mode
  for mode in $MODES; do
    move_mode "$mode"
  done
  log "done. bring the target up to the latest migrations with:"
  log "  bash scripts/bootstrap_services/driver-local-bootstrap.sh"
}

main "$@"
