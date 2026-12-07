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
# Owner decision 2026-12-05: Centralized Admin manages every KarryAm service
# through the admin back office, on staging only (bin/admin-hq-staging.py).
KARRYGO_DEPLOY_ENVIRONMENT=staging python3 bin/admin-hq-staging.py owner driver-dispatch-delivery-service

# Explicit staging road-routing authority; production must supply its own managed endpoint.
KARRYGO_DEPLOY_ENVIRONMENT=staging python3 bin/dispatch-routing-staging.py "$SVC_ENV_PATH"
