#!/usr/bin/env bash
# Service-local settings newer Dispatch releases require (deploy-staging-auto.yml
# runs this on the server before the service's preflight and deploy).
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
source bin/lib.sh
load_service driver-dispatch-delivery-service
# Signs and verifies Dispatch share-tracking links; nothing else holds it.
ensure_generated_secret "$SVC_ENV_PATH" DISPATCH_TRACK_TOKEN_SECRET
