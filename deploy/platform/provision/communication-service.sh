#!/usr/bin/env bash
# Provision hook for communication-service (deploy-staging-auto.yml).
#
#   communication-service.sh check "<input names>"   read only
#   communication-service.sh apply "<input names>"   NAME=value lines on stdin
#   communication-service.sh wire  ""                after the service is healthy
#
# apply creates /opt/karrygo/communication-service/{db.env,communication.env}
# (mode 600) when missing: a generated database password, one generated HMAC
# secret per calling service, and the CF Meet platform credential from the
# staging secret STAGING_COMMUNICATION_CFMEET_CREDENTIAL. Existing settings are
# never overwritten; a missing or placeholder credential is filled in only.
#
# wire gives each caller (customer, vendor, dispatch, taxi, hauling, fleet) its
# URL and its own secret when the caller has none yet, and prints
# "REAPPLY <service>" for each caller whose settings changed.
#
# Prints names and states only, never values.
set -euo pipefail
umask 077
mode="${1:-}"; inputs="${2:-}"
cd "$(dirname "$0")/.."
source bin/lib.sh
load_service communication-service
DB_ENV="$SVC_DIR/db.env"
URL="http://karrygo-communication-service:8116"

# caller service | private settings file | URL key | secret key
CALLERS="vendor-service|/opt/karrygo/vendor-service/vendor.env|VENDOR_COMMUNICATION_URL|VENDOR_COMMUNICATION_SECRET
customer-service|/opt/karrygo/customer-service/customer.env|CUSTOMER_COMMUNICATION_URL|CUSTOMER_COMMUNICATION_SECRET
driver-dispatch-delivery-service|/opt/karrygo/dispatch-delivery-service/dispatch.env|DISPATCH_COMMUNICATION_URL|DISPATCH_COMMUNICATION_SECRET
driver-taxi-service|/opt/karrygo/taxi-service/taxi.env|TAXI_COMMUNICATION_URL|TAXI_COMMUNICATION_SECRET
driver-hauling-service|/opt/karrygo/hauling-service/hauling.env|HAULING_COMMUNICATION_URL|HAULING_COMMUNICATION_SECRET
fleet-partner-service|/opt/karrygo/fleet-partner-service/fleet.service.env|FLEET_PARTNER_COMMUNICATION_SERVICE_BASE_URL|FLEET_PARTNER_COMMUNICATION_SERVICE_SECRET"

gen() { head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
value() { # file key -> value (never printed by callers)
  sed -n "s/^$2=//p" "$1" | tail -1 | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//"
}
credential_ok() { [ -f "$SVC_ENV_PATH" ] && [[ "$(value "$SVC_ENV_PATH" COMMUNICATION_CFMEET_CREDENTIAL)" == cfmk_* ]]; }
has_input() { [[ " $inputs " == *" $1 "* ]]; }

# set_key file key value: replace or append, keep mode 600 and ownership.
set_key() {
  local file="$1" key="$2" val="$3" tmp
  tmp="$(mktemp "$(dirname "$file")/.provision.XXXXXX")"
  awk -v k="$key" -v v="$val" 'BEGIN { done = 0 }
    index($0, k "=") == 1 { if (!done) { print k "=" v; done = 1 }; next }
    { print }
    END { if (!done) print k "=" v }' "$file" >"$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$file"
}

case "$mode" in
  check)
    if [ -f "$SVC_ENV_PATH" ] && [ -f "$DB_ENV" ]; then
      check_service_files
      credential_ok || has_input COMMUNICATION_CFMEET_CREDENTIAL ||
        die "COMMUNICATION_CFMEET_CREDENTIAL is not a cfmk_ CF Meet credential; add the staging environment secret STAGING_COMMUNICATION_CFMEET_CREDENTIAL (a CF Meet sandbox platform credential, cfmk_sbx_...)"
    else
      [ -w "$KARRYGO_ROOT" ] || [ -w "$SVC_DIR" ] || die "$KARRYGO_ROOT is not writable by $(id -un)"
      has_input COMMUNICATION_CFMEET_CREDENTIAL ||
        die "communication-service needs a CF Meet platform credential: add the staging environment secret STAGING_COMMUNICATION_CFMEET_CREDENTIAL (cfmk_sbx_...)"
    fi
    echo "PROVISION_CHECK communication-service ok"
    ;;
  apply)
    credential=""
    while IFS= read -r line; do
      case "$line" in COMMUNICATION_CFMEET_CREDENTIAL=*) credential="${line#*=}" ;; esac
    done
    [ -z "$credential" ] || [[ "$credential" == cfmk_* ]] || die "the provided CF Meet credential is not a cfmk_ platform credential"
    mkdir -p "$SVC_DIR"; chmod 700 "$SVC_DIR"
    if [ ! -f "$DB_ENV" ]; then
      printf 'POSTGRES_USER=cosmicforge_logistics\nPOSTGRES_PASSWORD=%s\nPOSTGRES_DB=communication_service\n' "$(gen)" >"$DB_ENV"
      chmod 600 "$DB_ENV"
      echo "PROVISIONED db.env"
    fi
    if [ ! -f "$SVC_ENV_PATH" ]; then
      [ -n "$credential" ] || die "no CF Meet credential provided (STAGING_COMMUNICATION_CFMEET_CREDENTIAL)"
      secrets=""
      while IFS='|' read -r caller _ _ _; do
        secrets="${secrets:+$secrets,}$caller=$(gen)"
      done <<<"$CALLERS"
      {
        echo "APP_ENV=staging"
        echo "HTTP_ADDR=:8116"
        echo "COMMUNICATION_MIGRATION=true"
        echo "COMMUNICATION_DATABASE_URL=postgres://$(value "$DB_ENV" POSTGRES_USER):$(value "$DB_ENV" POSTGRES_PASSWORD)@karrygo-communication-db:5432/$(value "$DB_ENV" POSTGRES_DB)?sslmode=disable"
        echo "COMMUNICATION_SERVICE_SECRETS=$secrets"
        echo "COMMUNICATION_CFMEET_BASE_URL=https://api.cfmeet.com"
        echo "COMMUNICATION_CFMEET_CREDENTIAL=$credential"
        echo "COMMUNICATION_VIEW_DAYS=30"
        echo "COMMUNICATION_KEEP_DAYS=90"
        echo "COMMUNICATION_SESSION_TTL_SECONDS=3600"
      } >"$SVC_ENV_PATH"
      chmod 600 "$SVC_ENV_PATH"
      echo "PROVISIONED communication.env callers=$(wc -l <<<"$CALLERS")"
    elif ! credential_ok; then
      [ -n "$credential" ] || die "communication.env has no CF Meet credential and none was provided"
      set_key "$SVC_ENV_PATH" COMMUNICATION_CFMEET_CREDENTIAL "$credential"
      echo "PROVISIONED cfmeet-credential"
    fi
    check_service_files
    grep -q '^APP_ENV=staging$' "$SVC_ENV_PATH" || die "communication.env is not explicitly staging"
    echo "PROVISION_APPLY communication-service ok"
    ;;
  wire)
    [ "$(docker inspect -f '{{.State.Health.Status}}' "$SVC_CONTAINER" 2>/dev/null)" = healthy ] ||
      die "communication-service is not healthy; callers are not wired"
    all="$(value "$SVC_ENV_PATH" COMMUNICATION_SERVICE_SECRETS)"
    while IFS='|' read -r caller file url_key secret_key; do
      if [ ! -f "$file" ] || [ ! -w "$file" ]; then
        echo "WIRE_SKIPPED $caller settings file not writable"
        continue
      fi
      secret="$(printf '%s\n' "$all" | tr ',' '\n' | sed -n "s/^$caller=//p")"
      [ -n "$secret" ] || { echo "WIRE_SKIPPED $caller no secret issued"; continue; }
      if [ -n "$(value "$file" "$url_key")" ] && [ "$(value "$file" "$secret_key")" = "$secret" ]; then
        echo "WIRED $caller unchanged"
        continue
      fi
      if [ -n "$(value "$file" "$url_key")" ] && [ "$(value "$file" "$secret_key")" != "$secret" ] &&
         [ -n "$(value "$file" "$secret_key")" ]; then
        echo "WIRE_SKIPPED $caller already has a different communication secret (left unchanged)"
        continue
      fi
      set_key "$file" "$url_key" "$URL"
      set_key "$file" "$secret_key" "$secret"
      echo "WIRED $caller changed"
      echo "REAPPLY $caller"
    done <<<"$CALLERS"
    ;;
  *) echo "usage: communication-service.sh check|apply|wire <inputs>" >&2; exit 2 ;;
esac
