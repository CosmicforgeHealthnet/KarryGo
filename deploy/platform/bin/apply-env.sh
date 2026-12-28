#!/usr/bin/env bash
# Makes a service pick up changes to its settings (env) file.
#
#   apply-env.sh <service-key>
#
# Why this exists: "docker restart" does NOT re-read a settings file. Docker
# copies the values into the container when it is created, so the container has
# to be recreated. This recreates only the program container(s) on the version
# that is already deployed, then waits until it is healthy again.
source "$(dirname "$0")/lib.sh"

[ $# -eq 1 ] || die "usage: apply-env.sh <service-key>"
# After the driver-service cutover the taxi, dispatch and hauling modes run
# inside driver-service (their rows leave services.tsv), but their settings
# still live in taxi.env, dispatch.env and hauling.env. A change to one of
# those rebuilds modes.env and recreates driver-service; it never starts an
# old container next to it (two Dispatch consumers, two owners of one name).
case "$1" in
  driver-taxi-service|driver-dispatch-delivery-service|driver-hauling-service)
    if ! grep -qE "^$1[[:space:]]*[|]" "$REGISTRY" && grep -qE '^driver-service[[:space:]]*[|]' "$REGISTRY"; then
      log "$1 runs inside driver-service; applying the change there"
      bash "$PLATFORM_DIR/settings/driver-service.sh"
      set -- driver-service
    fi
    ;;
esac
load_service "$1"
check_service_files
[ -f "$SVC_RELEASE" ] || die "$SVC_KEY has no release.env yet; deploy it first."

targets=(app)
grep -qE '^  worker:' "$SVC_COMPOSE" && targets+=(worker)

log "recreating ${targets[*]} of $SVC_KEY with the updated settings ($(current_image))"
svc_compose up -d --no-deps --force-recreate "${targets[@]}"

for c in $(app_containers); do
  log "waiting for $c to report healthy"
  if ! wait_healthy "$c" 120; then
    docker logs --tail 40 "$c" 2>&1 | redact | sed 's/^/    /' >&2 || true
    if disable_admin_override; then
      svc_compose up -d --no-deps --force-recreate "${targets[@]}"
      for d in $(app_containers); do wait_healthy "$d" 120 || true; done
    fi
    die "$c is not healthy with the new settings. Check the value you changed in $SVC_ENV_PATH, then run this again."
  fi
done
log "$SVC_KEY is healthy with the updated settings"
