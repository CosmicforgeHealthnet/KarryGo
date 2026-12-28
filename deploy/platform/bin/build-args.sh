#!/usr/bin/env bash
# Prints the docker build arguments that locate a service's source, for
# services/Dockerfile. Usage: build-args.sh <service-key>
#
# Most services live in services/<key>. The three driver modes now live
# together in one Go module, services/driver-service, each in its own folder
# with its own migrations, seeds and command; they keep their service keys
# (image names, containers, env files) until the combined driver-service
# replaces them.
set -euo pipefail
key="${1:?service key required}"
case "$key" in
  driver-taxi-service)              mode=taxi ;;
  driver-dispatch-delivery-service) mode=dispatch ;;
  driver-hauling-service)           mode=hauling ;;
  *) printf -- '--build-arg SERVICE_DIR=%s\n' "$key"; exit 0 ;;
esac
printf -- '--build-arg SERVICE_DIR=%s\n' "$key"
printf -- '--build-arg SERVICE_MODULE=driver-service\n'
printf -- '--build-arg SERVICE_HOME=%s\n' "$mode"
printf -- '--build-arg SERVICE_CMD=./%s/cmd\n' "$mode"
