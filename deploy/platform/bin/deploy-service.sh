#!/usr/bin/env bash
# Deploys one service to a given image, safely.
#
#   deploy-service.sh <service-key> <image>
#   e.g. deploy-service.sh customer-service ghcr.io/cosmicforgehealthnet/customer-service:3f9c1e2...
#
# In order, it:
#   1. checks the private settings files exist and are owner-only (mode 600)
#   2. downloads the image
#   3. starts the service's own database/Redis if it has them
#   4. prepares database tables (migrate=script services; others do it at startup)
#   5. starts the new version and waits until Docker reports it "healthy"
#   6. if it never gets healthy, puts the previous version back and fails
#
# The GitHub workflow calls this; you can also run it by hand on the server.
source "$(dirname "$0")/lib.sh"

[ $# -eq 2 ] || die "usage: deploy-service.sh <service-key> <image>"
load_service "$1"
NEW_IMAGE="$2"

# No automated transition or binary fallback may ignore migration 070's fence.
# This hold has no environment-variable bypass. Lift only in a separately
# reviewed transition after live consumer/receipt/rollback certification.
[ "$SVC_KEY" != driver-dispatch-delivery-service ] || die "Dispatch transition BLOCKED: use the reviewed stop/migrate/verify/start recovery plan; no automated deploy or downgrade"
# driver-service carries Dispatch, so the same hold applies. Its first start is
# the reviewed cutover in docs/driver-merge-cutover.md, never this script.
[ "$SVC_KEY" != driver-service ] || die "driver-service transition BLOCKED: it runs Dispatch; follow docs/driver-merge-cutover.md (no automated deploy or downgrade)"

case "$NEW_IMAGE" in
  *:latest|*:staging) die "refusing a reusable tag ($NEW_IMAGE). Deploy an immutable :<commit> tag so it can be rolled back." ;;
esac

log "== deploying $SVC_KEY -> $NEW_IMAGE"
check_service_files
python3 "$PLATFORM_DIR/bin/check-admin-disabled.py" "$SVC_ENV_PATH"

# Operator-provisioned, image-specific certification is mandatory for Admin.
if [ "$SVC_KEY" = admin-backoffice-service ]; then
  python3 "$PLATFORM_DIR/network/admin_policy.py" --validate-bind "${ADMIN_PRIVATE_BIND_IP:-127.0.0.1}"
  check_private_file "$SVC_DIR/bridge.certification"
  grep -Fxq "$NEW_IMAGE" "$SVC_DIR/bridge.certification" || die "Admin image lacks operator certification"
  check_private_file "$SVC_DIR/admin.migrate.env"
fi

# Commit-tagged images never change, so a copy already on the server is the
# right one. The pipeline pre-downloads every image it builds (while it is
# logged in to GHCR), which is what lets a private image be deployed by hand.
if docker image inspect "$NEW_IMAGE" >/dev/null 2>&1; then
  log "the image is already on the server"
else
  log "downloading the image"
  docker pull -q "$NEW_IMAGE" >/dev/null \
    || die "could not download $NEW_IMAGE. If the image is private on GHCR, let the pipeline download it (any push to staging that builds it), or log the server in: docker login ghcr.io"
fi

# Write the new release to a side file first; release.env only changes once the
# new version is healthy, so a failed deploy leaves the record pointing at the
# version that is actually running.
NEW_RELEASE="$SVC_DIR/release.next.env"
printf 'IMAGE=%s\n' "$NEW_IMAGE" >"$NEW_RELEASE"
PREV_IMAGE="$(current_image || true)"

has_compose_service() { grep -qE "^  $1:" "$SVC_COMPOSE"; }

# 3. The service's own database and Redis (new services only).
deps=()
has_compose_service db && deps+=(db)
has_compose_service redis && deps+=(redis)
if [ "${#deps[@]}" -gt 0 ]; then
  log "making sure ${deps[*]} is up"
  RELEASE_OVERRIDE="$NEW_RELEASE" svc_compose up -d --wait "${deps[@]}"
fi

# Helpers that are neither program, database nor Redis (e.g. media's virus
# scanner). Started if missing, never recreated when already running; they can
# take minutes to become healthy, so the deploy does not wait for them.
helpers="$(awk '
  /^services:/ { in_services = 1; next }
  /^[^ #]/     { in_services = 0 }
  in_services && /^  [a-z][a-z0-9_-]*:/ { s = $1; sub(":", "", s); if (s != "app" && s != "worker" && s != "db" && s != "redis" && s != "migrate") print s }
' "$SVC_COMPOSE")"
if [ -n "$helpers" ]; then
  log "making sure $(echo $helpers) is running"
  # shellcheck disable=SC2086
  RELEASE_OVERRIDE="$NEW_RELEASE" svc_compose up -d --no-recreate $helpers
fi

# 4. Database tables.
if [ "$SVC_MIGRATE" = "bridge" ]; then
  log "applying bridge-only migrations with isolated DDL credentials"
  RELEASE_OVERRIDE="$NEW_RELEASE" svc_compose run --rm --no-deps -T migrate
elif [ "$SVC_MIGRATE" = "script" ]; then
  log "preparing database tables (migrate.sh, setting $SVC_DB_URL_VAR)"
  RELEASE_OVERRIDE="$NEW_RELEASE" svc_compose run --rm --no-deps -T \
    -e MIGRATE_DB_URL_VAR="$SVC_DB_URL_VAR" \
    --entrypoint /srv/app/migrate.sh app
else
  log "database tables: the service prepares them itself at startup ($SVC_MIGRATE)"
fi

# 5. Start the new version of the program containers.
if [[ "${KARRYGO_DEPLOY_ENVIRONMENT:-}" = staging && "$SVC_KEY" = driver-hauling-service ]]; then
  source "$PLATFORM_DIR/bin/hauling-staging-adoption.sh"
  hauling_adopt_if_needed
fi
targets=(app)
has_compose_service worker && targets+=(worker)
log "starting ${targets[*]}"
RELEASE_OVERRIDE="$NEW_RELEASE" svc_compose up -d --no-deps "${targets[@]}"

healthy=true
for c in $(app_containers); do
  log "waiting for $c to report healthy (up to 2 minutes)"
  if ! wait_healthy "$c" 120; then
    healthy=false
    warn "$c did not become healthy. Its last log lines:"
    docker logs --tail 40 "$c" 2>&1 | redact | sed 's/^/    /' >&2 || true
    break
  fi
done

if $healthy; then
  if [ -n "$PREV_IMAGE" ] && [ "$PREV_IMAGE" != "$NEW_IMAGE" ]; then
    printf 'IMAGE=%s\n' "$PREV_IMAGE" >"$SVC_RELEASE_PREV"
  fi
  mv "$NEW_RELEASE" "$SVC_RELEASE"
  log "== $SVC_KEY is healthy on $NEW_IMAGE"
  exit 0
fi

# 6. Automatic rollback.
rm -f "$NEW_RELEASE"
if [ -n "$PREV_IMAGE" ] && [ "$PREV_IMAGE" != "$NEW_IMAGE" ]; then
  warn "putting the previous version back: $PREV_IMAGE"
  svc_compose up -d --no-deps "${targets[@]}"
  prev_ok=true
  for c in $(app_containers); do
    wait_healthy "$c" 120 || { prev_ok=false; warn "$c is not healthy on the previous version either. Look at: docker logs $c"; }
  done
  # The staging HQ admin channels must never keep a service down.
  if ! $prev_ok && disable_admin_override; then
    svc_compose up -d --no-deps --force-recreate "${targets[@]}"
    for c in $(app_containers); do
      wait_healthy "$c" 120 || warn "$c is not healthy without the admin channels either. Look at: docker logs $c"
    done
  fi
  warn "note: database table changes from the failed version (if any) are NOT undone; they are designed to be additive."
else
  warn "no previous version is recorded, so there is nothing to roll back to."
fi
die "deploy of $SVC_KEY to $NEW_IMAGE failed (see the log lines above)"
