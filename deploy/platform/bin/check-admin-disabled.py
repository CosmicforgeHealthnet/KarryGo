"""Reject privileged Admin rollout flags before any release mutation.

Never print environment values. Missing flags preserve disabled code defaults.

Environment awareness (owner decision 2026-12-05): the admin back office is
live on STAGING ONLY. Enabled Admin flags are accepted only when BOTH

  * the caller is the staging pipeline (KARRYGO_DEPLOY_ENVIRONMENT=staging,
    exported by auto-deploy-one.sh and staging-special.sh), and
  * the settings file itself declares exactly one APP_ENV=staging.

Anything else (production, an unset environment, a file without APP_ENV, a
manual release bundle) keeps the strict rule: every Admin flag must be false
or absent. Analytics stays blocked everywhere: its disclosure is a privacy
decision that is still open.

The staging-only Compose override written by admin-hq-staging.py
(admin-hq-staging.override.yml next to the settings file) is checked by the
same rule, so an override carrying enabled flags can never reach production.
"""
import json
import os
import sys
from pathlib import Path

OVERRIDE_NAME = "admin-hq-staging.override.yml"


def is_admin_flag(key):
    return (key.startswith("ADMIN_") or "_ADMIN_" in key) and key.endswith("_ENABLED")


def enabled(value):
    return str(value).strip().strip("\"'") not in {"", "false"}


def dotenv(path):
    values = []
    for line in Path(path).read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, separator, value = line.removeprefix("export ").partition("=")
        if separator:
            values.append((key.strip(), value.strip().strip("\"'")))
    return values


def staging_file(values):
    return [v for k, v in values if k == "APP_ENV"] == ["staging"]


def override_flags(path):
    """(key, value) environment pairs of every service in a staging override."""
    data = json.loads(Path(path).read_text())
    pairs = []
    for service in (data.get("services") or {}).values():
        env = service.get("environment") or {}
        if isinstance(env, list):
            env = dict(item.split("=", 1) for item in env if "=" in item)
        pairs.extend((str(k), str(v)) for k, v in env.items())
    return pairs


def check(path, environment=None):
    if environment is None:
        environment = os.environ.get("KARRYGO_DEPLOY_ENVIRONMENT", "")
    values = dotenv(path)
    override = Path(path).parent / OVERRIDE_NAME
    pairs = list(values)
    if override.is_file():
        pairs += override_flags(override)
    staging = environment == "staging" and staging_file(values)
    for key, value in pairs:
        if not is_admin_flag(key) or not enabled(value):
            continue
        if "ANALYTICS" in key:
            raise ValueError("Admin analytics stays disabled (privacy decision open): " + key)
        if not staging:
            raise ValueError("privileged Admin release flag is not disabled: " + key)


if __name__ == "__main__":
    check(sys.argv[1])
