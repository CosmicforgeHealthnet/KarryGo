#!/usr/bin/env bash
# Staging-only settings for the admin back office (deploy-staging-auto.yml runs
# this on the server before its preflight and deploy).
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
# Owner decision 2026-12-05: the bridge is live on staging only. Generates (once)
# the bridge<->owner secrets and the policy signing key, rebuilds and signs the
# all-capabilities staging policy when the capability set changes, and writes
# the staging override admin-auto-deploy.py accepts on staging only.
KARRYGO_DEPLOY_ENVIRONMENT=staging python3 bin/admin-hq-staging.py bridge
