#!/usr/bin/env bash
# Acceptance test for the automatic Dispatch forward migration, with real
# Docker, real PostgreSQL 16 and Dispatch's real migration files.
#
# The staging state is reproduced: the schema is installed the way CI and the
# earlier deploys installed it, recorded in karrygo_deploy_migrations up to the
# 070/079 fence, and served by a running "previous" image. Then the real
# staging-special.sh deploys candidate images through the real Compose file:
#
#   1. healthy candidate with the new migrations  -> COMPLETED
#   2. candidate whose new migration is broken     -> REFUSED in rehearsal,
#                                                    nothing changed
#   3. candidate that migrates but never gets ready -> RECOVERED: database
#                                                    restored, previous image
#
# The stand-in images carry Dispatch's migrations, migrate.sh and a tiny HTTP
# server that reports /ready only once the image's newest migration is
# recorded. Runs on a disposable CI host only (it creates /opt/karrygo).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MIGRATIONS="$ROOT/services/driver-dispatch-delivery-service/migrations"
PLATFORM="$ROOT/deploy/platform"
REPO=ghcr.io/cosmicforgehealthnet/driver-dispatch-delivery-service
APP=karrygo-dispatch-delivery-service
DB=karrygo-dispatch-delivery-db
FENCE_HEAD=79   # the live ledger head the 070/071 fence requires
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

[ "${CI:-}" = true ] || { echo "refusing to run outside CI (creates /opt/karrygo)" >&2; exit 2; }

fail() { echo "FAIL: $*" >&2; docker ps -a >&2 || true; exit 1; }
sha() { printf '%040x' "$1"; }
dbq() { docker exec -i "$DB" psql -X -q -tA -v ON_ERROR_STOP=1 -U cosmicforge_logistics -d dispatch_delivery_service -f -; }

number() { basename "$1" | sed -E 's/^0*([0-9]+).*/\1/'; }

build_image() { # tag mode files...
  local tag="$1" mode="$2" dir; shift 2
  dir="$WORK/ctx-$(echo "$tag" | tr ':/' '__')"
  mkdir -p "$dir/migrations"
  cp "$@" "$dir/migrations/"
  cp "$PLATFORM/bin/migrate.sh" "$dir/migrate.sh"
  cat >"$dir/service.sh" <<'SH'
#!/bin/sh
mkdir -p /tmp/www
latest="$(ls /srv/app/migrations | grep -E '\.up\.sql$' | sort | tail -1)"
(
  while :; do
    if [ "$MODE" = healthy ] &&
       psql "$DISPATCH_DELIVERY_DATABASE_URL" -X -tAc "SELECT 1 FROM karrygo_deploy_migrations WHERE filename = '$latest'" 2>/dev/null | grep -qx 1; then
      echo ok >/tmp/www/ready
    else
      rm -f /tmp/www/ready
    fi
    sleep 2
  done
) &
exec httpd -f -p 8103 -h /tmp/www
SH
  cat >"$dir/Dockerfile" <<DOCKER
FROM alpine:3.22
RUN apk add --no-cache postgresql16-client busybox-extras \\
    && addgroup -S cosmicforge && adduser -S cosmicforge -G cosmicforge
ENV MODE=$mode
WORKDIR /srv/app
COPY migrations ./migrations
COPY migrate.sh /srv/app/migrate.sh
COPY service.sh /bin/service.sh
RUN chmod 0755 /srv/app/migrate.sh /bin/service.sh
USER cosmicforge
ENTRYPOINT ["/bin/service.sh"]
DOCKER
  docker build -q --label "org.opencontainers.image.revision=${tag##*:}" -t "$tag" "$dir" >/dev/null
}

# ------------------------------------------------------------------ fixtures
mapfile -t ALL < <(find "$MIGRATIONS" -maxdepth 1 -name '*.sql' | sort)
OLD_FILES=(); NEW_UP=()
for f in "${ALL[@]}"; do
  case "$f" in
    */0000*) if [ "$(number "$f")" -le "$FENCE_HEAD" ]; then OLD_FILES+=("$f"); else case "$f" in *.up.sql) NEW_UP+=("$f");; esac; fi ;;
    *) OLD_FILES+=("$f") ;;
  esac
done
[ "${#NEW_UP[@]}" -gt 0 ] || fail "no migration beyond the fence head; nothing to certify"
echo "old files: ${#OLD_FILES[@]}; new forward migrations: $(for f in "${NEW_UP[@]}"; do basename "$f"; done | paste -sd' ' -)"

OLD="$REPO:$(sha 1)"; GOOD="$REPO:$(sha 2)"; BROKEN="$REPO:$(sha 3)"; STUCK="$REPO:$(sha 4)"
build_image "$OLD" healthy "${OLD_FILES[@]}"
build_image "$GOOD" healthy "${ALL[@]}"
build_image "$STUCK" unhealthy "${ALL[@]}"
printf 'SELECT this is not valid sql;\n' >"$WORK/000999_ci_broken.up.sql"
printf 'SELECT 1;\n' >"$WORK/000999_ci_broken.down.sql"
build_image "$BROKEN" healthy "${ALL[@]}" "$WORK/000999_ci_broken.up.sql" "$WORK/000999_ci_broken.down.sql"

sudo mkdir -p /opt/karrygo/dispatch-delivery-service
sudo chown -R "$(id -u):$(id -g)" /opt/karrygo
docker network create karrygo-net >/dev/null
docker volume create karrygo-dispatch-uploads >/dev/null
PW="ci$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"
docker run -d --name "$DB" --network karrygo-net -e POSTGRES_USER=cosmicforge_logistics \
  -e POSTGRES_PASSWORD="$PW" -e POSTGRES_DB=dispatch_delivery_service postgres:16-alpine >/dev/null
for _ in $(seq 1 90); do docker exec "$DB" pg_isready -h 127.0.0.1 -U cosmicforge_logistics -q 2>/dev/null && break; sleep 1; done
docker exec "$DB" pg_isready -h 127.0.0.1 -U cosmicforge_logistics -q || fail "database did not start"
ENV=/opt/karrygo/dispatch-delivery-service/dispatch.env
umask 077
printf 'APP_ENV=staging\nDISPATCH_DELIVERY_DATABASE_URL=postgres://cosmicforge_logistics:%s@%s:5432/dispatch_delivery_service?sslmode=disable\n' "$PW" "$DB" >"$ENV"
chmod 600 "$ENV"

# Install the schema exactly as CI does, then record it the way staging did.
for f in "$MIGRATIONS"/*.up.sql; do
  [ "$(number "$f")" -le "$FENCE_HEAD" ] || continue
  dbq <"$f" >/dev/null
done
docker run --rm --network karrygo-net --env-file "$ENV" -e MIGRATE_DB_URL_VAR=DISPATCH_DELIVERY_DATABASE_URL \
  --entrypoint /srv/app/migrate.sh "$OLD" --baseline >/dev/null
printf 'CREATE TABLE ci_preserved (n int PRIMARY KEY);\nINSERT INTO ci_preserved SELECT generate_series(1, 250);\n' | dbq >/dev/null
LEDGER_START="$(echo 'SELECT count(*) FROM karrygo_deploy_migrations;' | dbq)"

printf 'IMAGE=%s\n' "$OLD" >/opt/karrygo/dispatch-delivery-service/release.env
(cd "$PLATFORM/compose" && IMAGE="$OLD" docker compose -f driver-dispatch-delivery-service.yml --env-file /opt/karrygo/dispatch-delivery-service/release.env up -d --no-deps app)
for _ in $(seq 1 60); do [ "$(docker inspect -f '{{.State.Health.Status}}' "$APP")" = healthy ] && break; sleep 3; done
[ "$(docker inspect -f '{{.State.Health.Status}}' "$APP")" = healthy ] || fail "previous image did not start"

deploy() { bash "$PLATFORM/bin/staging-special.sh" driver-dispatch-delivery-service "$1" deploy; }
running_image() { docker inspect -f '{{.Config.Image}}' "$APP"; }
preserved() { echo 'SELECT count(*) FROM ci_preserved;' | dbq; }
ledger() { echo 'SELECT count(*) FROM karrygo_deploy_migrations;' | dbq; }

# ---------------------------------------------- 2. broken migration: refused
echo "== broken candidate"
if out="$(deploy "$BROKEN" 2>&1)"; then fail "broken candidate deployed"; fi
grep -q 'result=REFUSED phase=rehearse' <<<"$out" || { echo "$out"; fail "broken candidate not refused in rehearsal"; }
[ "$(running_image)" = "$OLD" ] || fail "previous image no longer running after refusal"
[ "$(ledger)" = "$LEDGER_START" ] || fail "ledger changed after refusal"
[ "$(preserved)" = 250 ] || fail "rows changed after refusal"
[ -z "$(docker ps -aq --filter name=karrygo-dispatch-migration-rehearsal)" ] || fail "rehearsal sandbox left behind"

# ------------------------------------------- 3. unready candidate: recovered
echo "== candidate that never becomes ready"
if out="$(deploy "$STUCK" 2>&1)"; then fail "unready candidate deployed"; fi
grep -q 'result=RECOVERED phase=start' <<<"$out" || { echo "$out"; fail "unready candidate not recovered"; }
[ "$(running_image)" = "$OLD" ] || fail "previous image not restored"
[ "$(docker inspect -f '{{.State.Health.Status}}' "$APP")" = healthy ] || fail "restored previous image not healthy"
[ "$(ledger)" = "$LEDGER_START" ] || fail "ledger not restored to the recovery point"
[ "$(preserved)" = 250 ] || fail "rows not restored"
[ "$(sed -n 's/^IMAGE=//p' /opt/karrygo/dispatch-delivery-service/release.env)" = "$OLD" ] || fail "release record moved"

# ---------------------------------------------------- 1. healthy: completed
echo "== healthy candidate"
out="$(deploy "$GOOD" 2>&1)" || { echo "$out"; fail "healthy candidate failed"; }
echo "$out" | grep '^DISPATCH_MIGRATION'
grep -q 'result=COMPLETED' <<<"$out" || fail "no completion evidence"
grep -q 'rehearsal_recovery=ok' <<<"$out" || fail "recovery restore was not rehearsed"
[ "$(running_image)" = "$GOOD" ] || fail "candidate not running"
[ "$(docker inspect -f '{{.State.Health.Status}}' "$APP")" = healthy ] || fail "candidate not healthy"
[ "$(ledger)" = "$((LEDGER_START + ${#NEW_UP[@]}))" ] || fail "ledger does not record exactly the new migrations"
for f in "${NEW_UP[@]}"; do
  [ "$(echo "SELECT count(*) FROM karrygo_deploy_migrations WHERE filename = '$(basename "$f")';" | dbq)" = 1 ] || fail "missing $(basename "$f")"
done
[ "$(preserved)" = 250 ] || fail "rows lost by the live migration"
[ "$(sed -n 's/^IMAGE=//p' /opt/karrygo/dispatch-delivery-service/release.env)" = "$GOOD" ] || fail "release record not updated"
[ "$(sed -n 's/^IMAGE=//p' /opt/karrygo/dispatch-delivery-service/release.previous.env)" = "$OLD" ] || fail "previous release not recorded"
ls /opt/karrygo/backups/predeploy/driver-dispatch-delivery-service-*.sql.gz >/dev/null || fail "no cluster backup"

# A second run with the same image must be a verified no-op.
out="$(deploy "$GOOD" 2>&1)" || { echo "$out"; fail "re-deploy of the running image failed"; }
grep -q 'Already running exact candidate image' <<<"$out" || fail "re-deploy was not a no-op"

echo "DISPATCH_FORWARD_MIGRATION_ACCEPTANCE_OK new=${#NEW_UP[@]} ledger=$(ledger)"
