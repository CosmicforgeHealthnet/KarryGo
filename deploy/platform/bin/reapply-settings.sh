#!/usr/bin/env bash
# Recreate a service's program containers on the image already deployed so
# they pick up settings changed by a provision hook (deploy-staging-auto.yml).
#
#   reapply-settings.sh <service>
set -euo pipefail
umask 077
svc="$1"
[[ "$svc" =~ ^[a-z0-9-]+$ ]] || exit 2
cd "$(dirname "$0")/.."
source bin/lib.sh
if [ "$svc" = vendor-service ]; then
  image="$(docker inspect -f '{{.Config.Image}}' karrygo-vendor-api-staging)"
  vendor() {
    VENDOR_IMAGE="$image" VENDOR_ENV_FILE=/opt/karrygo/vendor-service/vendor.env \
      docker compose -f "$PLATFORM_DIR/vendor.yml" -f /opt/karrygo/vendor-service/network.override.yml "$@"
  }
  vendor up -d --no-deps --force-recreate vendor-api
  wait_healthy karrygo-vendor-api-staging 180 || die "Vendor API not healthy with updated settings"
  vendor up -d --no-deps --force-recreate vendor-worker
  wait_healthy karrygo-vendor-worker-staging 60 || die "Vendor worker not running with updated settings"
  log "vendor-service is healthy with the updated settings"
  exit 0
fi
exec bash bin/apply-env.sh "$svc"
