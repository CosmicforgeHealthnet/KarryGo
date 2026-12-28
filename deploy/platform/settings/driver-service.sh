#!/usr/bin/env bash
# Staging settings for driver-service, the one container that runs the taxi,
# dispatch and hauling modes plus the driver account (deploy-staging-auto.yml
# runs this on the server before the service's preflight and deploy; it only
# runs once driver-service has a row in services.tsv, which the cutover in
# docs/driver-merge-cutover.md adds).
#
# 1. The driver account's own secrets are generated once in driver.env (only
#    driver-service signs and checks them; an existing real value is kept).
# 2. modes.env is rebuilt from the three old services' settings files, so each
#    mode keeps exactly the settings, database and Redis it has today. Those
#    files stay the one place to change a mode's settings.
#
# Admin HQ is not wired here: admin-hq-staging.py writes one override per
# owner container, and this container holds three owners. Until that exists
# the modes run with their admin channels at the code defaults (off). See the
# cutover runbook.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
source bin/lib.sh

home="$KARRYGO_ROOT/driver-service"
taxi="$KARRYGO_ROOT/taxi-service/taxi.env"
dispatch="$KARRYGO_ROOT/dispatch-delivery-service/dispatch.env"
hauling="$KARRYGO_ROOT/hauling-service/hauling.env"

for f in "$home/driver.env" "$home/db.env" "$taxi" "$dispatch" "$hauling"; do
  check_private_file "$f"
done

for key in DRIVER_ACCESS_TOKEN_SECRET DRIVER_REFRESH_TOKEN_SECRET DRIVER_OTP_SECRET; do
  ensure_generated_secret "$home/driver.env" "$key"
done

python3 bin/driver-service-env.py "$home/modes.env" "$taxi" "$dispatch" "$hauling"
