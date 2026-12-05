#!/usr/bin/env bash
# Staging-only settings for verification-compliance-service (deploy-staging-auto.yml runs this on the
# server before the service's preflight and deploy).
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
# Owner decision 2026-12-05: Centralized Admin manages every KarryAm service
# through the admin back office, on staging only. Joins the private admin
# network, mounts this owner's bridge secrets and the signed staging policy,
# and switches its admin channels on (bin/admin-hq-staging.py).
KARRYGO_DEPLOY_ENVIRONMENT=staging python3 bin/admin-hq-staging.py owner verification-compliance-service
