#!/usr/bin/env bash
# Build the same deterministic staging package for release and verification.
set -euo pipefail
out=${1:?output directory}
mkdir -p "$out"
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -buildvcs=false -trimpath \
  -o "$out/hq-staging-policy" ./services/admin-backoffice-service/cmd/hq-staging-policy
cp deploy/platform/bin/{promote-karryam-read-policy,recover-karryam-read-pilot}.py "$out/"
cp deploy/platform/systemd/karryam-admin-lifecycle{,-alert}.service deploy/platform/systemd/karryam-admin-lifecycle.timer "$out/"
(cd "$out" && sha256sum hq-staging-policy *.py *.service *.timer > lifecycle.sha256)
