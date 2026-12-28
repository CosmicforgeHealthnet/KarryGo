#!/usr/bin/env bash
# Automatic, certified forward migration of Dispatch on staging.
#
#   dispatch-forward-migrate.sh <candidate-image> <previous-image>
#
# Started by staging-special.sh when the candidate image's migration manifest
# differs from the running image's. Nothing here needs a person: every phase
# proves its own precondition and either changes nothing or recovers.
#
# Phases (each refuses to continue on any surprise):
#   1. analyze  (read only)  already-shipped migrations are byte-identical in
#      the candidate; the pending set in the live ledger is exactly the new
#      files; every pending file sorts after every applied file; the 070/071
#      relay fence is intact; only the one Dispatch container can run.
#   2. rehearse (no live change) the live database is dumped and restored into
#      a throwaway Postgres with no network; the candidate migrate.sh runs
#      there as the live migration role, twice (the second run must be a
#      no-op); every pre-existing table must survive with no fewer rows; then
#      the recovery restore is itself rehearsed and must reproduce the
#      pre-migration row counts exactly.
#   3. stop     every Dispatch consumer loses its restart policy and stops.
#   4. backup   quiesced pg_dump (recovery point) and pg_dumpall (cluster).
#   5. migrate  the candidate migrate.sh applies the pending files.
#   6. verify   ledger complete, tables and rows preserved, fence intact.
#   7. start    only the candidate starts; health, image and revision proven.
#
# Recovery: before phase 5 the previous container is simply restarted. From
# phase 5 on, the database is restored from the quiesced recovery point (the
# restore was rehearsed in phase 2) and the previous image is started again.
# If the candidate already ran and created relay operations (possible external
# side effects), the restore is refused and Dispatch HOLDS stopped instead.
#
# Evidence: DISPATCH_MIGRATION lines (names, counts, states only; the Actions
# log of this repository is public) and a private copy under
# /opt/karrygo/backups/dispatch-migrations/<stamp>/.
set -euo pipefail
umask 077
[ "$#" -eq 2 ] || { echo "usage: dispatch-forward-migrate.sh <candidate-image> <previous-image>" >&2; exit 2; }
IMAGE="$1"
OLD_IMAGE="$2"
[[ "$IMAGE" =~ ^ghcr\.io/cosmicforgehealthnet/driver-dispatch-delivery-service:[0-9a-f]{40}$ ]] || { echo "invalid candidate image" >&2; exit 2; }
[ -n "$OLD_IMAGE" ] || { echo "previous image required" >&2; exit 2; }
REVISION="${IMAGE##*:}"

# shellcheck source=/dev/null
source "$(dirname "$0")/lib.sh"
load_service driver-dispatch-delivery-service
APP="$SVC_CONTAINER"
DB="karrygo-${SVC_HOME%-service}-db"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)-$$"
EVIDENCE_DIR="$KARRYGO_ROOT/backups/dispatch-migrations/$STAMP"
mkdir -p "$EVIDENCE_DIR"
PHASE=analyze
SANDBOX=""
OLD_RESTART=""
NEXT_RELEASE=""
OLD_RELEASE=""
SANDBOX_ENV=""

say() {
  echo "DISPATCH_MIGRATION $*"
  printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*" >>"$EVIDENCE_DIR/evidence.log"
}

# SQL travels on stdin so the shell never expands it; -tA prints bare values.
dbq() {
  docker exec -i "$DB" sh -c 'psql -X -q -tA -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}" -f -'
}
dbq_admin() {
  docker exec -i "$DB" sh -c 'psql -X -q -tA -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d postgres -f -'
}
sbq() { # database
  docker exec -i "$SANDBOX" psql -X -q -tA -v ON_ERROR_STOP=1 -U "$DB_OWNER" -d "$1" -f -
}

COUNT_SQL="SELECT format('SELECT %L || '' '' || count(*) FROM %I.%I', table_name, table_schema, table_name)
  FROM information_schema.tables
 WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
 ORDER BY table_name \\gexec"

# compare_counts <before-file> <after-file> <ge|eq>: every table in <before>
# must exist in <after> with no fewer (ge) or exactly as many (eq) rows.
compare_counts() {
  awk -v mode="$3" '
    NR == FNR { before[$1] = $2; next }
    { after[$1] = $2 }
    END {
      bad = 0
      for (t in before) {
        if (!(t in after)) { print "missing table " t; bad = 1; continue }
        if (mode == "ge" && after[t] + 0 < before[t] + 0) { print "rows lost in " t; bad = 1 }
        if (mode == "eq" && after[t] + 0 != before[t] + 0) { print "row count differs in " t; bad = 1 }
      }
      exit bad
    }' "$1" "$2"
}

migration_manifest() { # image dir
  docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges \
    --entrypoint sh "$1" -ec 'cd "$1"; find . -type f -name "*.sql" | sort | while IFS= read -r f; do sha256sum "$f"; done' sh "$2"
}

# Leading-number ordering identical to migrate.sh.
order_files() {
  grep -E '\.sql$' | grep -vE '(\.down\.sql|_down\.sql)$' |
    awk 'match($0, /^[0-9]+/) { printf "%d\t%s\n", substr($0, RSTART, RLENGTH) + 0, $0; next } { printf "999999999\t%s\n", $0 }' |
    sort -n -s -k1,1 | cut -f2
}

migrate_with() { # release-file migrate.sh-args...
  local release="$1"; shift
  RELEASE_OVERRIDE="$release" svc_compose run --rm --no-deps -T \
    -e MIGRATE_DB_URL_VAR="$SVC_DB_URL_VAR" \
    --entrypoint /srv/app/migrate.sh app "$@" </dev/null
}

consumers() {
  local c img
  for c in $(docker ps -a --format '{{.Names}}'); do
    img="$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null)" || continue
    # driver-service runs Dispatch too (taxi, dispatch and hauling in one image).
    case "$img" in *driver-dispatch-delivery-service*|*dispatch-delivery*|*/driver-service:*) echo "$c" ;; esac
  done
}
running_consumers() {
  local c
  for c in $(consumers); do
    [ "$(docker inspect -f '{{.State.Running}}' "$c")" = true ] && echo "$c"
  done
  return 0
}

fence_proof() {
  dbq <<'SQL'
SELECT (EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='dispatch_fleet_relay_operations' AND column_name='readback_required')
AND to_regclass('public.dispatch_fleet_relay_readback_audit') IS NOT NULL
AND EXISTS (SELECT 1 FROM karrygo_deploy_migrations WHERE filename LIKE '000070_%')
AND EXISTS (SELECT 1 FROM karrygo_deploy_migrations WHERE filename LIKE '000079_%'))::text;
SQL
}
relay_count() { echo "SELECT count(*) FROM dispatch_fleet_relay_operations;" | dbq; }

# restore_database <query-fn> <dump>: replace the Dispatch database with the
# custom-format dump. Used identically by the rehearsal and the recovery.
restore_live_database() {
  local dump="$1"
  printf 'SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = :%s AND pid <> pg_backend_pid();\n' "'d'" |
    docker exec -i "$DB" sh -c 'psql -X -q -tA -v ON_ERROR_STOP=1 -v d="${POSTGRES_DB:-$POSTGRES_USER}" -U "$POSTGRES_USER" -d postgres -f -' >/dev/null
  docker exec -i "$DB" sh -c 'dropdb -U "$POSTGRES_USER" --if-exists "${POSTGRES_DB:-$POSTGRES_USER}" && createdb -U "$POSTGRES_USER" -O "$POSTGRES_USER" "${POSTGRES_DB:-$POSTGRES_USER}"' </dev/null
  docker exec -i "$DB" sh -c 'pg_restore -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}" --exit-on-error --single-transaction' <"$dump"
}

cleanup() {
  [ -n "$SANDBOX" ] && docker rm -f -v "$SANDBOX" >/dev/null 2>&1 || true
  [ -n "$SANDBOX_ENV" ] && rm -f "$SANDBOX_ENV" || true
  [ -n "$NEXT_RELEASE" ] && rm -f "$NEXT_RELEASE" || true
  [ -n "$OLD_RELEASE" ] && rm -f "$OLD_RELEASE" || true
}

restart_previous_container() {
  docker update --restart="${OLD_RESTART:-unless-stopped}" "$APP" >/dev/null 2>&1 || true
  docker start "$APP" >/dev/null 2>&1 || true
  wait_healthy "$APP" 180
}

recover() {
  local relay_now
  warn "Dispatch migration failed during $PHASE; recovering from the quiesced recovery point"
  if docker container inspect "$APP" >/dev/null 2>&1; then
    docker update --restart=no "$APP" >/dev/null 2>&1 || true
    docker stop -t 30 "$APP" >/dev/null 2>&1 || true
  fi
  if [ "$PHASE" = start ]; then
    relay_now="$(relay_count 2>/dev/null || echo unknown)"
    if [ "$relay_now" != "$RELAY_BEFORE" ]; then
      say "result=HOLD phase=$PHASE reason=candidate_created_relay_operations relay_before=$RELAY_BEFORE relay_now=$relay_now"
      return 1
    fi
  fi
  restore_live_database "$EVIDENCE_DIR/quiesced.dump" >>"$EVIDENCE_DIR/recovery.log" 2>&1 || {
    say "result=HOLD phase=$PHASE reason=restore_failed"; return 1; }
  echo "$COUNT_SQL" | dbq | sort >"$EVIDENCE_DIR/recovered.counts"
  compare_counts "$EVIDENCE_DIR/quiesced.counts" "$EVIDENCE_DIR/recovered.counts" eq >>"$EVIDENCE_DIR/recovery.log" || {
    say "result=HOLD phase=$PHASE reason=restored_counts_differ"; return 1; }
  [ "$(echo 'SELECT count(*) FROM karrygo_deploy_migrations;' | dbq)" = "$LEDGER_BEFORE" ] || {
    say "result=HOLD phase=$PHASE reason=restored_ledger_differs"; return 1; }
  OLD_RELEASE="$(mktemp "$SVC_DIR/release.XXXXXX")"
  printf 'IMAGE=%s\n' "$OLD_IMAGE" >"$OLD_RELEASE"
  RELEASE_OVERRIDE="$OLD_RELEASE" svc_compose up -d --no-deps app >>"$EVIDENCE_DIR/recovery.log" 2>&1 &&
    wait_healthy "$APP" 180 &&
    [ "$(docker inspect -f '{{.Image}}' "$APP")" = "$(docker image inspect -f '{{.Id}}' "$OLD_IMAGE")" ] || {
      say "result=HOLD phase=$PHASE reason=previous_image_not_healthy"; return 1; }
  say "result=RECOVERED phase=$PHASE database=restored_from_recovery_point running=previous_image"
}

on_exit() {
  local rc=$?
  trap - EXIT
  if [ "$rc" -ne 0 ]; then
    case "$PHASE" in
      analyze|rehearse) say "result=REFUSED phase=$PHASE changed=nothing" ;;
      stop|backup)
        if restart_previous_container; then
          say "result=REFUSED phase=$PHASE changed=nothing previous_container=restored"
        else
          say "result=HOLD phase=$PHASE previous_container=not_healthy"
        fi ;;
      migrate|verify|start) recover || true ;;
    esac
  fi
  cleanup
  exit "$rc"
}
trap on_exit EXIT

# ------------------------------------------------------------------ 1. analyze
log "== 1. analyze the candidate migration set (read only)"
[ "$(docker inspect -f '{{.State.Running}}' "$DB" 2>/dev/null)" = true ] || die "database container $DB is not running"
[ "$(docker inspect -f '{{.State.Running}}' "$APP" 2>/dev/null)" = true ] || die "$APP is not running"
docker image inspect "$OLD_IMAGE" >/dev/null || die "previous image is not on the server"
docker image inspect "$IMAGE" >/dev/null 2>&1 || docker pull -q "$IMAGE" >/dev/null || die "could not download $IMAGE"
label="$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$IMAGE")"
[ "$label" = "$REVISION" ] || die "candidate revision label $label does not match $REVISION"
say "candidate=$IMAGE previous=$OLD_IMAGE"

migration_manifest "$OLD_IMAGE" /srv/app/migrations >"$EVIDENCE_DIR/before.manifest"
migration_manifest "$IMAGE" /srv/app/migrations >"$EVIDENCE_DIR/after.manifest"
[ -s "$EVIDENCE_DIR/before.manifest" ] && [ -s "$EVIDENCE_DIR/after.manifest" ] || die "migration manifests are empty"
# Shipped migrations are immutable: every previous file must be byte-identical.
changed_shipped="$(comm -23 <(sort "$EVIDENCE_DIR/before.manifest") <(sort "$EVIDENCE_DIR/after.manifest") | awk '{print $2}')"
[ -z "$changed_shipped" ] || die "already-shipped migrations were edited or removed: $(echo $changed_shipped)"
new_files="$(comm -13 <(awk '{print $2}' "$EVIDENCE_DIR/before.manifest" | sort) <(awk '{print $2}' "$EVIDENCE_DIR/after.manifest" | sort) | sed 's#^\./##')"
expected="$(printf '%s\n' "$new_files" | order_files | paste -sd' ' -)"
[ -n "$expected" ] || die "manifest changed but no new forward migration exists"
for f in $expected; do [[ "$f" =~ ^[0-9A-Za-z_.-]+$ ]] || die "unexpected migration file name"; done
for f in $expected; do
  down="${f%.up.sql}.down.sql"
  if printf '%s\n' "$new_files" | grep -qxF "$down"; then say "pending=$f down=present"; else say "pending=$f down=absent"; fi
done

NEXT_RELEASE="$(mktemp "$SVC_DIR/release.XXXXXX")"
printf 'IMAGE=%s\n' "$IMAGE" >"$NEXT_RELEASE"
status="$(migrate_with "$NEXT_RELEASE" --status)"
printf '%s\n' "$status" >"$EVIDENCE_DIR/status.before"
pending="$(printf '%s\n' "$status" | awk '$1 == "PENDING" { print $2 }' | paste -sd' ' -)"
[ "$pending" = "$expected" ] || die "live pending set [$pending] differs from the candidate's new migrations [$expected]"
last_applied="$(printf '%s\n' "$status" | awk '$1 == "applied" { print $2 }' | order_files | tail -1)"
first_pending="${expected%% *}"
num() { printf '%s\n' "$1" | sed -E 's/^0*([0-9]+).*/\1/'; }
[ -n "$last_applied" ] || die "the live ledger records no applied migrations"
[ "$(num "$first_pending")" -gt "$(num "$last_applied")" ] || die "pending $first_pending does not sort after applied $last_applied"
say "ordering=ok last_applied=$last_applied first_pending=$first_pending"

[ "$(fence_proof)" = true ] || die "Dispatch 070/071 relay fence not proven"
running="$(running_consumers | paste -sd' ' -)"
[ "$running" = "$APP" ] || die "running Dispatch containers are [$running]; only $APP may run"
LEDGER_BEFORE="$(echo 'SELECT count(*) FROM karrygo_deploy_migrations;' | dbq)"
say "analyze=ok ledger=$LEDGER_BEFORE fence=intact consumers=1"

# ----------------------------------------------------------------- 2. rehearse
PHASE=rehearse
log "== 2. rehearse on an isolated restored copy"
read -r DB_OWNER DB_NAME <<<"$(docker exec "$DB" sh -c 'printf "%s %s\n" "$POSTGRES_USER" "${POSTGRES_DB:-$POSTGRES_USER}"')"
[[ "$DB_OWNER" =~ ^[a-z_][a-z0-9_]*$ && "$DB_NAME" =~ ^[a-z_][a-z0-9_]*$ ]] || die "unexpected database identity"
# The live migration role (from the private settings file; only its name is used).
MIGRATE_ROLE="$(python3 - "$SVC_ENV_PATH" "$SVC_DB_URL_VAR" <<'PY'
import sys
from pathlib import Path
from urllib.parse import urlsplit
var = sys.argv[2]
for line in Path(sys.argv[1]).read_text().splitlines():
    if line.startswith(var + "="):
        print(urlsplit(line.split("=", 1)[1].strip().strip("\"'")).username or "")
        break
PY
)"
[[ "$MIGRATE_ROLE" =~ ^[a-z_][a-z0-9_]*$ ]] || die "could not identify the live migration role"
pg_image="$(docker inspect -f '{{.Config.Image}}' "$DB")"
docker exec "$DB" sh -c 'pg_dump -Fc -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}"' >"$EVIDENCE_DIR/rehearsal.dump"
docker exec "$DB" sh -c 'pg_dumpall -g -U "$POSTGRES_USER"' >"$EVIDENCE_DIR/globals.sql"
[ -s "$EVIDENCE_DIR/rehearsal.dump" ] || die "rehearsal dump is empty"
docker exec -i "$DB" pg_restore -l <"$EVIDENCE_DIR/rehearsal.dump" >/dev/null || die "rehearsal dump is not readable"

SANDBOX="karrygo-dispatch-migration-rehearsal-$STAMP"
sandbox_pw="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
docker run -d --name "$SANDBOX" --network none --memory 1g --pids-limit 256 \
  -e POSTGRES_USER="$DB_OWNER" -e POSTGRES_PASSWORD="$sandbox_pw" -e POSTGRES_DB="$DB_NAME" "$pg_image" >/dev/null
for _ in $(seq 1 60); do
  docker exec "$SANDBOX" pg_isready -h 127.0.0.1 -U "$DB_OWNER" -d "$DB_NAME" -q 2>/dev/null && break
  sleep 2
done
docker exec "$SANDBOX" pg_isready -h 127.0.0.1 -U "$DB_OWNER" -d "$DB_NAME" -q || die "rehearsal database did not start"
# Roles first (the owner already exists, so its CREATE ROLE harmlessly fails).
docker exec -i "$SANDBOX" psql -X -q -U "$DB_OWNER" -d postgres -f - <"$EVIDENCE_DIR/globals.sql" >>"$EVIDENCE_DIR/rehearsal.log" 2>&1 || true
docker exec -i "$SANDBOX" pg_restore -U "$DB_OWNER" -d "$DB_NAME" --exit-on-error --single-transaction \
  <"$EVIDENCE_DIR/rehearsal.dump" >>"$EVIDENCE_DIR/rehearsal.log" 2>&1 || die "rehearsal restore failed"
echo "$COUNT_SQL" | sbq "$DB_NAME" | sort >"$EVIDENCE_DIR/rehearsal-before.counts"
say "rehearsal_restore=ok tables=$(wc -l <"$EVIDENCE_DIR/rehearsal-before.counts")"

# The candidate migrates as the live migration role, with no route anywhere
# but the sandbox loopback.
migrate_pw="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf "ALTER ROLE %s WITH LOGIN PASSWORD '%s';\n" "$MIGRATE_ROLE" "$migrate_pw" | sbq postgres >/dev/null
SANDBOX_ENV="$(mktemp)"
printf 'MIGRATE_DB_URL_VAR=%s\n%s=postgres://%s:%s@127.0.0.1:5432/%s?sslmode=disable\n' \
  "$SVC_DB_URL_VAR" "$SVC_DB_URL_VAR" "$MIGRATE_ROLE" "$migrate_pw" "$DB_NAME" >"$SANDBOX_ENV"
sandbox_migrate() {
  docker run --rm --network "container:$SANDBOX" --read-only --tmpfs /tmp \
    --cap-drop ALL --security-opt no-new-privileges --env-file "$SANDBOX_ENV" \
    --entrypoint /srv/app/migrate.sh "$IMAGE" "$@" </dev/null
}
sandbox_migrate >>"$EVIDENCE_DIR/rehearsal.log" 2>&1 || die "candidate migrations failed on the rehearsal copy"
again="$(sandbox_migrate 2>>"$EVIDENCE_DIR/rehearsal.log")"
printf '%s\n' "$again" | grep -q '^  applying' && die "a second migration run applied files again"
[ -z "$(sandbox_migrate --status | awk '$1 == "PENDING"')" ] || die "migrations still pending on the rehearsal copy"
echo "$COUNT_SQL" | sbq "$DB_NAME" | sort >"$EVIDENCE_DIR/rehearsal-after.counts"
compare_counts "$EVIDENCE_DIR/rehearsal-before.counts" "$EVIDENCE_DIR/rehearsal-after.counts" ge >>"$EVIDENCE_DIR/rehearsal.log" ||
  die "the rehearsal lost a table or rows"
say "rehearsal_migrate=ok idempotent=yes data=preserved tables_after=$(wc -l <"$EVIDENCE_DIR/rehearsal-after.counts")"

# Rehearse the recovery restore exactly as it would run on the live database.
echo "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$DB_NAME' AND pid <> pg_backend_pid();" | sbq postgres >/dev/null
docker exec "$SANDBOX" sh -c 'dropdb -U "$POSTGRES_USER" "$POSTGRES_DB" && createdb -U "$POSTGRES_USER" -O "$POSTGRES_USER" "$POSTGRES_DB"' >>"$EVIDENCE_DIR/rehearsal.log" 2>&1
docker exec -i "$SANDBOX" pg_restore -U "$DB_OWNER" -d "$DB_NAME" --exit-on-error --single-transaction \
  <"$EVIDENCE_DIR/rehearsal.dump" >>"$EVIDENCE_DIR/rehearsal.log" 2>&1 || die "rehearsed recovery restore failed"
echo "$COUNT_SQL" | sbq "$DB_NAME" | sort >"$EVIDENCE_DIR/rehearsal-recovered.counts"
compare_counts "$EVIDENCE_DIR/rehearsal-before.counts" "$EVIDENCE_DIR/rehearsal-recovered.counts" eq >>"$EVIDENCE_DIR/rehearsal.log" ||
  die "the rehearsed recovery restore did not reproduce the original rows"
say "rehearsal_recovery=ok"
docker rm -f -v "$SANDBOX" >/dev/null
SANDBOX=""
rm -f "$SANDBOX_ENV" "$EVIDENCE_DIR/rehearsal.dump"
SANDBOX_ENV=""

# --------------------------------------------------------------------- 3. stop
PHASE=stop
log "== 3. stop every Dispatch consumer"
OLD_RESTART="$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$APP")"
for c in $(consumers); do docker update --restart=no "$c" >/dev/null; done
docker stop -t 30 "$APP" >/dev/null
[ -z "$(running_consumers)" ] || die "a Dispatch consumer is still running"
say "consumers_running=0"

# ------------------------------------------------------------------- 4. backup
PHASE=backup
log "== 4. quiesced recovery point"
docker exec "$DB" sh -c 'pg_dump -Fc -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}"' >"$EVIDENCE_DIR/quiesced.dump"
[ -s "$EVIDENCE_DIR/quiesced.dump" ] && docker exec -i "$DB" pg_restore -l <"$EVIDENCE_DIR/quiesced.dump" >/dev/null || die "recovery point is empty or unreadable"
mkdir -p "$KARRYGO_ROOT/backups/predeploy"
cluster="$KARRYGO_ROOT/backups/predeploy/$SVC_KEY-$STAMP.sql.gz"
docker exec "$DB" sh -c 'pg_dumpall -U "$POSTGRES_USER"' | gzip >"$cluster"
[ -s "$cluster" ] && gzip -t "$cluster" || die "cluster backup is empty or damaged"
echo "$COUNT_SQL" | dbq | sort >"$EVIDENCE_DIR/quiesced.counts"
RELAY_BEFORE="$(relay_count)"
say "recovery_point=ok cluster_backup=$(basename "$cluster") tables=$(wc -l <"$EVIDENCE_DIR/quiesced.counts") relay_rows=$RELAY_BEFORE"

# ------------------------------------------------------------------ 5. migrate
PHASE=migrate
log "== 5. apply the certified migrations"
migrate_with "$NEXT_RELEASE" >"$EVIDENCE_DIR/migrate.log" 2>&1 || die "migrate.sh failed on the live database"
say "migrate=ok applied=$(grep -c '^  applying' "$EVIDENCE_DIR/migrate.log" || true)"

# ------------------------------------------------------------------- 6. verify
PHASE=verify
[ -z "$(migrate_with "$NEXT_RELEASE" --status | awk '$1 == "PENDING"')" ] || die "migrations still pending"
for f in $expected; do
  [ "$(echo "SELECT count(*) FROM karrygo_deploy_migrations WHERE filename = '$f';" | dbq)" = 1 ] || die "ledger is missing $f"
done
echo "$COUNT_SQL" | dbq | sort >"$EVIDENCE_DIR/migrated.counts"
compare_counts "$EVIDENCE_DIR/quiesced.counts" "$EVIDENCE_DIR/migrated.counts" ge >"$EVIDENCE_DIR/verify.log" || die "live migration lost a table or rows"
[ "$(fence_proof)" = true ] || die "relay fence lost after migration"
say "verify=ok ledger=$(echo 'SELECT count(*) FROM karrygo_deploy_migrations;' | dbq) data=preserved fence=intact"

# -------------------------------------------------------------------- 7. start
PHASE=start
log "== 7. start the candidate"
RELEASE_OVERRIDE="$NEXT_RELEASE" svc_compose up -d --no-deps app
if ! wait_healthy "$APP" 180; then
  # Redacted, bounded diagnostics: the reason a candidate failed must be
  # visible in the deploy log, without settings values.
  docker inspect -f 'state={{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{end}} exit={{.State.ExitCode}} restarts={{.RestartCount}}' "$APP" 2>/dev/null | sed 's/^/DISPATCH_MIGRATION candidate_/' || true
  docker logs --tail 60 "$APP" 2>&1 | redact | sed 's/^/    candidate| /' || true
  die "candidate did not become healthy"
fi
[ "$(docker inspect -f '{{.Image}}' "$APP")" = "$(docker image inspect -f '{{.Id}}' "$IMAGE")" ] || die "running image is not the candidate"
[ "$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$(docker inspect -f '{{.Image}}' "$APP")")" = "$REVISION" ] ||
  die "running revision is not $REVISION"
running="$(running_consumers | paste -sd' ' -)"
[ "$running" = "$APP" ] || die "running Dispatch containers are [$running] after start"
docker exec "$APP" wget -q -O /dev/null "http://127.0.0.1:$SVC_PORT/ready" || die "candidate /ready failed"

printf 'IMAGE=%s\n' "$OLD_IMAGE" >"$SVC_RELEASE_PREV"
mv "$NEXT_RELEASE" "$SVC_RELEASE"
NEXT_RELEASE=""
PHASE=done
find "$KARRYGO_ROOT/backups/dispatch-migrations" -mindepth 1 -maxdepth 1 -type d -mtime +14 -exec rm -rf {} + 2>/dev/null || true
say "result=COMPLETED revision=$REVISION health=healthy evidence=$EVIDENCE_DIR"
