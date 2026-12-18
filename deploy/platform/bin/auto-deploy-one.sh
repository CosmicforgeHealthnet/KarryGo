#!/usr/bin/env bash
# Deploy one service on the staging server (deploy-staging-auto.yml).
#
#   auto-deploy-one.sh <service> <image>
#
# Special lifecycles go through staging-special.sh. Every other service gets a
# verified pre-deploy database backup, its own migration path, then
# deploy-service.sh, which health-checks and restores the previous image
# automatically when the new one is not healthy.
set -euo pipefail
umask 077
svc="$1"; image="$2"
[[ "$svc" =~ ^[a-z0-9-]+$ && "$image" =~ ^ghcr\.io/cosmicforgehealthnet/$svc:[0-9a-f]{40}$ ]] || exit 2
cd "$(dirname "$0")/.."
source bin/lib.sh
# This script exists only in the staging pipeline; the Admin flag gate
# (check-admin-disabled.py) accepts staging Admin enablement only with this.
export KARRYGO_DEPLOY_ENVIRONMENT=staging
case "$svc" in
  vendor-service|driver-dispatch-delivery-service|admin-backoffice-service|api-gateway|partner-web-service|analytics-service)
    exec bash bin/staging-special.sh "$svc" "$image" deploy ;;
esac
load_service "$svc"
# Pre-deploy database backup (kept 7 days).
dir="$KARRYGO_ROOT/backups/predeploy"; mkdir -p "$dir"
# Every service's database container is karrygo-<home minus -service>-db.
db="karrygo-${SVC_HOME%-service}-db"
if [ "$(docker inspect -f '{{.State.Running}}' "$db" 2>/dev/null)" = true ]; then
  out="$dir/$svc-$(date -u +%Y%m%dT%H%M%SZ)-$$.sql.gz"
  docker exec "$db" sh -c 'pg_dumpall -U "$POSTGRES_USER"' | gzip > "$out"
  test -s "$out" && gzip -t "$out"
  echo "backed up database to $out"
else
  if [ "$svc" = driver-hauling-service ] && docker container inspect "$SVC_CONTAINER" >/dev/null 2>&1; then
    echo "::error::Existing staging hauling app requires a running database and verified backup"
    exit 1
  fi
  [ "$svc" != notification-service ] || { echo "::error::Notification database backup required"; exit 1; }
  echo "no running database container for $svc; skipping backup"
fi
find "$dir" -name '*.sql.gz' -mtime +7 -delete || true
docker image inspect "$image" >/dev/null 2>&1 || docker pull -q "$image" >/dev/null
if [ "$svc" = notification-service ]; then
  # This command exists in the newly built image only. Never run it from the
  # generic rollback path or start another consumer.
  migration_release=$(mktemp "$SVC_DIR/migration.XXXXXX")
  trap 'rm -f "$migration_release"' EXIT
  printf 'IMAGE=%s\n' "$image" > "$migration_release"
  RELEASE_OVERRIDE="$migration_release" svc_compose run --rm --no-deps -T app --migrate-only </dev/null
  rm -f "$migration_release"
  trap - EXIT
  templates=$(docker exec -i "$db" sh -c 'psql -X -qAt -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}"' <<'SQL'
SELECT count(*) FROM notification_templates
WHERE locale='en-NG' AND key IN ('fleet.escalation.due','fleet.communication.message','fleet.automation.notice');
SQL
  )
  [ "$templates" = 3 ] || { echo "::error::Fleet notification migration evidence missing"; exit 1; }
  echo "NOTIFICATION_MIGRATION_EVIDENCE fleet_templates=3"
fi
bash bin/deploy-service.sh "$svc" "$image"
expected="${image##*:}"
for container in $(app_containers); do
  actual_image=$(docker inspect -f '{{.Image}}' "$container")
  revision=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$actual_image")
  [ "$revision" = "$expected" ] || { echo "::error::$container runs revision $revision, expected $expected"; exit 1; }
  wait_healthy "$container" 60 || { echo "::error::$container is not healthy"; exit 1; }
  echo "RUNTIME_EVIDENCE service=$svc container=$container revision=$revision"
done
