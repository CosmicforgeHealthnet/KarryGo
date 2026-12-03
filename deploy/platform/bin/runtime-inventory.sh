#!/usr/bin/env bash
# Read-only runtime inventory for reconcile-staging.py. Runs on the server.
#
#   runtime-inventory.sh <service>:<container> ...
#
# Prints "<service> <container> <revision>" per target, where revision is the
# image's org.opencontainers.image.revision label, or missing / unhealthy /
# unknown. Never prints settings or environment values.
set -euo pipefail
docker info --format '{{.ServerVersion}}' >/dev/null
for item in "$@"; do
  service="${item%%:*}"; container="${item#*:}"
  revision=missing
  if docker container inspect "$container" >/dev/null 2>&1; then
    state=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$container")
    image=$(docker inspect -f '{{.Image}}' "$container")
    if [ "$state" = healthy ] || [ "$state" = running ]; then
      revision=$(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$image")
      revision="${revision:-unknown}"
      [ "$revision" != '<no value>' ] || revision=unknown
    else
      revision=unhealthy
    fi
  fi
  printf '%s %s %s\n' "$service" "$container" "$revision"
done
