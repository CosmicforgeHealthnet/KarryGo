#!/usr/bin/env bash
# Build the same deterministic staging package for release and verification.
set -euo pipefail
out=${1:?output directory}
revision=${GITHUB_SHA:-$(git rev-parse HEAD)}
[[ $revision =~ ^[0-9a-f]{40}$ ]]
mkdir -p "$out"
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -buildvcs=false -trimpath \
  -o "$out/hq-staging-policy" ./services/admin-backoffice-service/cmd/hq-staging-policy
cp deploy/platform/bin/{promote-karryam-read-policy,recover-karryam-read-pilot}.py "$out/"
cp deploy/platform/systemd/karryam-admin-lifecycle{,-alert}.service deploy/platform/systemd/karryam-admin-lifecycle.timer "$out/"
cp deploy/platform/bin/bootstrap-admin-lifecycle.py "$out/"
cp docs/admin-bridge/staging-credential-lifecycle.md "$out/INSTALL.md"
printf '%s\n' "$revision" > "$out/BUILD_SHA"
(
  cd "$out"
  sha256sum hq-staging-policy promote-karryam-read-policy.py recover-karryam-read-pilot.py \
    karryam-admin-lifecycle.service karryam-admin-lifecycle-alert.service karryam-admin-lifecycle.timer > runtime.sha256
  sha256sum BUILD_SHA INSTALL.md bootstrap-admin-lifecycle.py runtime.sha256 \
    hq-staging-policy promote-karryam-read-policy.py recover-karryam-read-pilot.py \
    karryam-admin-lifecycle.service karryam-admin-lifecycle-alert.service karryam-admin-lifecycle.timer > SHA256SUMS
)
if [[ -f deploy/platform/systemd/karryam-admin-lifecycle-runtime-authorization.json ]]; then
  cp deploy/platform/systemd/karryam-admin-lifecycle-runtime-authorization.json "$out/runtime-authorization.json"
  (cd "$out" && sha256sum runtime-authorization.json >> SHA256SUMS)
fi
