#!/usr/bin/env bash
# Read-only checks before the driver-service cutover (docs/driver-merge-cutover.md).
#
#   driver-cutover-preflight.sh <driver-service image>
#
# Changes nothing: no container is stopped, started or created, and no
# database is written. Prints PREFLIGHT lines (names and states only, never a
# setting's value) and exits non-zero on the first problem.
#
# What must hold before the old taxi, dispatch and hauling containers are
# stopped and driver-service takes their names:
#   1. The image is an immutable driver-service:<commit> tag and is pulled.
#   2. Every settings file is private (mode 600, readable by this account).
#   3. Each mode's database (and Redis, where it has its own) is running.
#   4. Dispatch's 070 relay fence is intact in its database.
#   5. Dispatch's migration ledger already holds EVERY migration in the image.
#      driver-service never migrates Dispatch itself; a pending file means
#      Dispatch must first be brought forward through its certified path
#      (staging-special.sh, dispatch-forward-migrate.sh) at the same commit.
#   6. modes.env can be generated: the three files agree on every key that
#      is not mode-prefixed (bin/driver-service-env.py, into a scratch file).
#   7. The three old containers run the same commit as the image, so starting
#      them again (rollback) meets the schema they expect.
set -euo pipefail
umask 077
[ "$#" -eq 1 ] || { echo "usage: driver-cutover-preflight.sh <driver-service image>" >&2; exit 2; }
IMAGE="$1"
source "$(dirname "$0")/lib.sh"

ok() { printf 'PREFLIGHT ok %s\n' "$*"; }
running() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" = true ]; }

[[ "$IMAGE" =~ ^ghcr\.io/cosmicforgehealthnet/driver-service:[0-9a-f]{40}$ ]] \
  || die "image must be ghcr.io/cosmicforgehealthnet/driver-service:<40-character commit>"
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image not pulled: $IMAGE (docker pull it first)"
ok "image"

home="$KARRYGO_ROOT/driver-service"
taxi="$KARRYGO_ROOT/taxi-service/taxi.env"
dispatch="$KARRYGO_ROOT/dispatch-delivery-service/dispatch.env"
hauling="$KARRYGO_ROOT/hauling-service/hauling.env"
for f in "$home/driver.env" "$home/db.env" "$taxi" "$dispatch" "$hauling"; do
  check_private_file "$f"
done
ok "settings files private"

for c in karrygo-taxi-db karrygo-taxi-redis karrygo-dispatch-delivery-db karrygo-hauling-db karrygo-hauling-redis; do
  running "$c" || die "mode data container not running: $c"
done
ok "mode databases running"

db=karrygo-dispatch-delivery-db
dispatch_sql() {
  docker exec -i "$db" sh -c 'psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}"'
}
fence="$(dispatch_sql <<'SQL'
SELECT (EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='dispatch_fleet_relay_operations' AND column_name='readback_required')
AND to_regclass('public.dispatch_fleet_relay_readback_audit') IS NOT NULL
AND EXISTS (SELECT 1 FROM karrygo_deploy_migrations WHERE filename LIKE '000070_%')
AND EXISTS (SELECT 1 FROM karrygo_deploy_migrations WHERE filename LIKE '000079_%'))::text;
SQL
)"
[ "$fence" = true ] || die "Dispatch 070 fence not proven"
ok "dispatch 070 fence"

# The image's Dispatch migrations, named as migrate.sh records them (*.down.sql
# is never applied). Listed in an isolated, read-only, networkless container.
wanted="$(docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges \
  --entrypoint sh "$IMAGE" -ec 'ls -1 /srv/app/dispatch/migrations | grep -E "\.sql$" | grep -vE "(\.down\.sql|_down\.sql)$" | sort')"
[ -n "$wanted" ] || die "no Dispatch migrations found in the image"
applied="$(dispatch_sql <<<'SELECT filename FROM karrygo_deploy_migrations ORDER BY filename;')"
pending="$(comm -23 <(printf '%s\n' "$wanted") <(printf '%s\n' "$applied" | sort))"
if [ -n "$pending" ]; then
  printf 'PREFLIGHT pending dispatch migration %s\n' $pending >&2
  die "Dispatch is behind this image: bring Dispatch forward through its certified path at the same commit first"
fi
ok "dispatch ledger complete ($(printf '%s\n' "$wanted" | wc -l | tr -d ' ') files)"

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
python3 "$PLATFORM_DIR/bin/driver-service-env.py" "$scratch/modes.env" "$taxi" "$dispatch" "$hauling" >/dev/null
ok "modes.env can be generated"

# Rollback starts the old containers again on the same databases. That is only
# safe if they run the same commit as the combined image: taxi and hauling
# migrate themselves at start-up, so a newer combined image could leave a
# schema the old ones do not know.
commit="${IMAGE##*:}"
for c in karrygo-taxi-service karrygo-dispatch-delivery-service karrygo-hauling-service; do
  ref="$(docker inspect -f '{{.Config.Image}}' "$c" 2>/dev/null)" || die "old container missing: $c"
  [ "${ref##*:}" = "$commit" ] || die "$c runs ${ref##*:}, not $commit: deploy the three modes at this commit first"
done
ok "old containers run commit $commit"

for c in karrygo-taxi-service karrygo-dispatch-delivery-service karrygo-hauling-service karrygo-driver-service; do
  if running "$c"; then printf 'PREFLIGHT state %s running\n' "$c"; else printf 'PREFLIGHT state %s not-running\n' "$c"; fi
done
ok "all checks passed; nothing was changed"
