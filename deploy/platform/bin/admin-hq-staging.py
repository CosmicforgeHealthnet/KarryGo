#!/usr/bin/env python3
"""Staging-only HQ control of KarryAm (owner decision 2026-12-05).

Centralized Admin (HQ) manages every KarryAm service through the admin back
office (the bridge). On STAGING ONLY this script, run by the settings hooks in
deploy/platform/settings/, puts the material in place that the bridge and each
owner service need for that:

  * a private Docker network (karrygo-admin-owner, internal: no egress) that
    the bridge and the owners join, so the bridge reaches each owner by its
    container name without joining karrygo-net;
  * one bridge<->owner HMAC secret per channel, generated once on the server
    and never replaced (the ensure_generated_secret rule, for key files);
  * the access-policy signing key, generated once and never replaced; only its
    PUBLIC key is trusted by the bridge and by every owner;
  * the signed all-capabilities staging policy (cmd/hq-staging-policy, built
    statically in CI and shipped in bin/), rebuilt only when the capability
    set, purposes or scope change, or when it nears expiry;
  * read-only Docker volumes holding exactly what each container needs
    (owner: its own keys + policy; bridge: every owner's keys + policy),
    owned by the image's non-root uid 100 so nothing on the host is widened;
  * a Compose override per service that mounts the volume, joins the network
    and switches the admin channels on.

Nothing here runs outside staging: every service must declare APP_ENV=staging
and the caller must be the staging pipeline. Secret and key values are never
printed. Analytics stays blocked (privacy decision open).

  admin-hq-staging.py owner <service-key>
  admin-hq-staging.py bridge
"""
import base64
import datetime
import hashlib
import io
import json
import os
import re
import secrets
import subprocess as sp
import sys
import tarfile
import tempfile
from pathlib import Path

ROOT = Path(os.environ.get("KARRYGO_ROOT", "/opt/karrygo"))
PLATFORM = Path(os.environ.get("PLATFORM_DIR", Path(__file__).resolve().parents[1]))
STATE = ROOT / "admin-hq-staging"
NETWORK = "karrygo-admin-owner"
BRIDGE_VOLUME = "karrygo-admin-hq-bridge"
MOUNT = "/run/admin-hq"
OVERRIDE = "admin-hq-staging.override.yml"
BRIDGE_HOME = ROOT / "admin-backoffice-service"
BRIDGE_OVERRIDE = BRIDGE_HOME / "admin-hq-staging.override.json"
BRIDGE_CONTAINER = "karrygo-admin-backoffice-service"
SIGNED_PILOT_NETWORK = "cf-staging-karryam-bridge"
HELPER_IMAGE = os.environ.get("ADMIN_HQ_STAGING_HELPER_IMAGE", "postgres:16-alpine")
POLICY_ID = "karryam-hq-staging-access"
KEY_ID = "karryam-hq-staging-policy-1"
# The fixed governance reference of the staging policy: the owner decision
# that put the admin back office live on staging (2026-12-05).
APPROVAL_REFERENCE = "KARRYAM-OWNER-DECISION-2026-12-05-STAGING-HQ-CONTROL"
POLICY_DAYS = 90
RENEW_DAYS = 30
MAX_POLICY_BYTES = 2 << 20
UID, GID = 100, 101
OPAQUE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:@/-]{0,127}$")

# Owners the bridge has capabilities for, deployed through the platform
# register (svc_compose picks up their override). Prefix = adminowner profile.
# Vendor is not listed: its staging Compose network is host-provisioned
# (network.override.yml), so its override cannot be composed safely from here.
OWNERS = {
    "customer-service": "CUSTOMER",
    "driver-taxi-service": "TAXI",
    "driver-dispatch-delivery-service": "DISPATCH",
    "driver-hauling-service": "HAULING",
    "fleet-partner-service": "FLEET_PARTNER",
    "notification-service": "NOTIFICATION",
    "partner-web-service": "PARTNER",
    "payment-wallet-service": "PAYMENT_WALLET",
    "referral-service": "REFERRAL",
    "support-dispute-service": "SUPPORT_DISPUTE",
    "verification-compliance-service": "VERIFICATION_COMPLIANCE",
}
CHANNELS = ("resource", "command-write", "command-readback")
# Bridge rollout switches. They request rollout and grant nothing: HQ
# permissions, the signed policy, owner contexts and HQ approvals still decide.
BRIDGE_FLAGS = (
    "ADMIN_REMOTE_ENABLED", "ADMIN_REMOTE_WRITES_ENABLED", "ADMIN_HQ_APPROVALS_ENABLED",
    "ADMIN_CUSTOMER_WRITES_ENABLED", "ADMIN_TAXI_WRITES_ENABLED", "ADMIN_DISPATCH_RECOVERY_ENABLED",
    "ADMIN_HAULING_RECOVERY_ENABLED", "ADMIN_FLEET_WRITES_ENABLED", "ADMIN_WALLET_WRITES_ENABLED",
    "ADMIN_REFERRAL_WRITES_ENABLED", "ADMIN_SUPPORT_WRITES_ENABLED", "ADMIN_VERIFICATION_WRITES_ENABLED",
    "ADMIN_NOTIFICATION_WRITES_ENABLED", "ADMIN_PARTNER_WRITES_ENABLED",
)


class Refused(Exception):
    """A diagnostic that names a key or an owner action, never a value."""


def log(message):
    print(message, flush=True)


def require(ok, message):
    if not ok:
        raise Refused(message)


# ---------------------------------------------------------------- inputs

def register():
    rows = {}
    for line in (PLATFORM / "services.tsv").read_text().splitlines():
        if line.strip() and not line.lstrip().startswith("#"):
            cols = [c.strip() for c in line.split("|")]
            rows[cols[0]] = {"home": cols[2], "container": cols[3], "port": cols[4], "env": cols[5]}
    return rows


def dotenv(path):
    values = {}
    for line in Path(path).read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.removeprefix("export ").split("=", 1)
            values[k.strip()] = v.strip().strip("\"'")
    return values


def inputs():
    """Non-secret pipeline inputs written by deploy-staging-auto.yml."""
    path = PLATFORM / "settings" / "hq-staging.inputs"
    values = dotenv(path) if path.is_file() else {}
    purposes = [p.strip() for p in (PLATFORM / "settings" / "hq-staging-purposes.txt").read_text().splitlines()
                if p.strip() and not p.lstrip().startswith("#")]
    return values, purposes


def scopes(values):
    """market:zone:organization:tenant tuples from the four HQ scope values."""
    market, organization = values.get("HQ_ADMIN_MARKET", ""), values.get("HQ_ADMIN_ORGANIZATION", "")
    zones = [z.strip() for z in values.get("HQ_ADMIN_ZONES", "").split(",") if z.strip()]
    tenants = [t.strip() for t in values.get("HQ_ADMIN_TENANTS", "").split(",") if t.strip()]
    if not (market and organization and zones and tenants):
        raise Refused(
            "HQ_ADMIN_SCOPE_MISSING: set the GitHub variables STAGING_HQ_ADMIN_MARKET, STAGING_HQ_ADMIN_ORGANIZATION, "
            "STAGING_HQ_ADMIN_ZONES and STAGING_HQ_ADMIN_TENANTS (repository or 'staging' environment) to the values of "
            "KARRYAM_ADMIN_MARKET, KARRYAM_ADMIN_ORGANIZATION, KARRYAM_ADMIN_ZONES and KARRYAM_ADMIN_TENANTS in HQ's "
            "karryam-admin.env. Until then the bridge and owners stay exactly as they are.")
    for value in [market, organization, *zones, *tenants]:
        require(OPAQUE.match(value) and value != "*" and ":" not in value and "," not in value,
                "HQ_ADMIN_SCOPE_INVALID: scope values must be opaque ids (no '*', ':' or ',')")
    return [f"{market}:{z}:{organization}:{t}" for z in zones for t in tenants]


# ---------------------------------------------------------------- staging identity

def container_env(name):
    out = sp.run(["docker", "inspect", "-f", "{{range .Config.Env}}{{println .}}{{end}}", name],
                 capture_output=True, text=True)
    if out.returncode:
        return None
    return dict(line.split("=", 1) for line in out.stdout.splitlines() if "=" in line)


def require_staging_caller():
    require(os.environ.get("KARRYGO_DEPLOY_ENVIRONMENT") == "staging",
            "not the staging pipeline (KARRYGO_DEPLOY_ENVIRONMENT=staging required); nothing changed")


def owner_env(service, rows):
    row = rows[service]
    path = ROOT / row["home"] / row["env"]
    require(path.is_file() and not path.is_symlink(), f"{service}: settings file missing")
    values = dotenv(path)
    require(values.get("APP_ENV") == "staging", f"{service}: settings file does not declare APP_ENV=staging; nothing changed")
    return values


# ---------------------------------------------------------------- generated material

def private_dir(path):
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    uid = os.getuid() if hasattr(os, "getuid") else path.stat().st_uid
    require(not path.is_symlink() and path.stat().st_uid == uid, f"{path} is not owned by the deploy account")
    os.chmod(path, 0o700)
    return path


def ensure_key_file(path):
    """A 32-byte base64url HMAC key, created once and never replaced."""
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        raw = path.read_text().strip()
        try:
            ok = len(base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4))) >= 32
        except ValueError:
            ok = False
        require(ok, f"existing {path.name} for {path.parent.name} is not a valid key; it is never replaced automatically")
        return False
    with os.fdopen(fd, "w") as f:
        f.write(base64.urlsafe_b64encode(secrets.token_bytes(32)).decode().rstrip("=") + "\n")
    return True


def ensure_secrets():
    base = private_dir(private_dir(STATE) / "secrets")
    for owner in OWNERS:
        directory = private_dir(base / owner)
        for channel in CHANNELS:
            if ensure_key_file(directory / (channel + ".key")):
                log(f"SETTING_GENERATED {owner} {channel}")
    return base


def policy_tool():
    tool = PLATFORM / "bin" / "hq-staging-policy"
    require(tool.is_file() and os.access(tool, os.X_OK),
            "bin/hq-staging-policy missing: the deploy workflow builds it (CGO_ENABLED=0) into the bundle")
    return str(tool)


def ensure_policy(scope_list, purposes):
    """Returns True when a new signed policy was installed."""
    require(purposes and len(purposes) <= 128 and all(OPAQUE.match(p) for p in purposes), "invalid purpose list")
    tool = policy_tool()
    key, public = STATE / "policy-signing.key", STATE / "policy-keys.json"
    policy, content = STATE / "policy.json", STATE / "policy.content.sha256"
    common = ["-id", POLICY_ID, "-approval-reference", APPROVAL_REFERENCE,
              "-scopes", ",".join(scope_list), "-purposes", ",".join(purposes)]
    # The signing key: generated once on the server, never replaced, never printed.
    result = sp.run([tool, *common, "-generate-key-file", str(key), "-key-id", KEY_ID,
                     "-public-keys-out", str(public), "-effective-at", "2000-01-01T00:00:00Z",
                     "-expires-at", "2000-01-02T00:00:00Z", "-out", os.devnull],
                    capture_output=True, text=True)
    require(result.returncode == 0, "policy signing key could not be prepared")
    if "SIGNING_KEY_GENERATED" in result.stderr:
        log("SETTING_GENERATED policy-signing-key")
    os.chmod(key, 0o600)
    # Content identity without times or version: the capability set, purposes
    # and scope. A new capability in the bridge changes it automatically.
    unsigned = sp.run([tool, *common, "-version", "1", "-effective-at", "2000-01-01T00:00:00Z",
                       "-expires-at", "2000-01-02T00:00:00Z"], capture_output=True)
    require(unsigned.returncode == 0, "staging policy could not be built")
    digest = hashlib.sha256(unsigned.stdout + public.read_bytes()).hexdigest()
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    current = None
    if policy.is_file() and content.is_file():
        try:
            current = json.loads(policy.read_text())["document"]
            if not isinstance(current, dict):
                current = None
        except (ValueError, KeyError, TypeError):
            current = None
    if current and content.read_text().strip() == digest:
        expires = datetime.datetime.fromisoformat(current["expires_at"].replace("Z", "+00:00"))
        if expires - now > datetime.timedelta(days=RENEW_DAYS):
            log("ADMIN_HQ_POLICY_CURRENT")
            return False
    # Version strictly increases on every change (owners pin revisions).
    version = int(now.timestamp())
    if current:
        version = max(version, int(current.get("version", 0)) + 1)
    fd, tmpname = tempfile.mkstemp(dir=STATE, prefix=".policy-")
    os.close(fd)
    signed = sp.run([tool, *common, "-version", str(version),
                     "-effective-at", (now - datetime.timedelta(minutes=1)).strftime("%Y-%m-%dT%H:%M:%SZ"),
                     "-expires-at", (now + datetime.timedelta(days=POLICY_DAYS)).strftime("%Y-%m-%dT%H:%M:%SZ"),
                     "-private-key-file", str(key), "-key-id", KEY_ID, "-out", tmpname],
                    capture_output=True, text=True)
    try:
        require(signed.returncode == 0, "staging policy could not be signed")
        size = os.path.getsize(tmpname)
        require(0 < size <= MAX_POLICY_BYTES, "signed staging policy exceeds the 2 MiB policy bound; reduce zones/tenants")
        os.chmod(tmpname, 0o600)
        # Write the restart marker before publishing a policy any consumer can
        # mount. A failed/interrupted settings run must resume the reload.
        pending = STATE / "policy-reload.pending"
        with os.fdopen(os.open(pending, os.O_CREAT | os.O_WRONLY, 0o600), "wb") as marker:
            marker.flush()
            os.fsync(marker.fileno())
        directory = os.open(STATE, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(directory)
            os.replace(tmpname, policy)
            os.fsync(directory)
        finally:
            os.close(directory)
    finally:
        if os.path.exists(tmpname):
            os.unlink(tmpname)
    content.write_text(digest + "\n")
    os.chmod(content, 0o600)
    log(f"ADMIN_HQ_POLICY_INSTALLED version={version}")
    return True


# ---------------------------------------------------------------- docker

def docker(*args, **kw):
    return sp.run(["docker", *args], capture_output=True, text=True, **kw)


def ensure_network():
    if docker("network", "inspect", NETWORK).returncode:
        result = docker("network", "create", "--internal", "--label", "karrygo.admin-hq-staging=true", NETWORK)
        require(result.returncode == 0, "private admin network could not be created")
        log("ADMIN_HQ_NETWORK_CREATED " + NETWORK)
    internal = docker("network", "inspect", "-f", "{{.Internal}}", NETWORK).stdout.strip()
    require(internal == "true", NETWORK + " exists but is not internal; refusing to use it")


def sync_volume(volume, files):
    """Make a read-only volume hold exactly files ({relative path: bytes}),
    owned by uid 100 (the images' non-root account). Skipped when unchanged."""
    digest = hashlib.sha256(json.dumps({k: hashlib.sha256(v).hexdigest() for k, v in sorted(files.items())}).encode()).hexdigest()
    marker = private_dir(STATE / "volumes") / (volume + ".sha256")
    exists = docker("volume", "inspect", volume).returncode == 0
    if exists and marker.is_file() and marker.read_text().strip() == digest:
        return False
    if not exists:
        require(docker("volume", "create", "--label", "karrygo.admin-hq-staging=true", volume).returncode == 0,
                "admin volume could not be created")
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w") as archive:
        dirs = sorted({str(Path(name).parent) for name in files if str(Path(name).parent) != "."})
        for name in dirs:
            info = tarfile.TarInfo(name)
            info.type, info.mode, info.uid, info.gid = tarfile.DIRTYPE, 0o500, UID, GID
            archive.addfile(info)
        for name, data in sorted(files.items()):
            info = tarfile.TarInfo(name)
            info.size, info.mode, info.uid, info.gid = len(data), 0o400, UID, GID
            archive.addfile(info, io.BytesIO(data))
    script = ("set -eu; find /dst -mindepth 1 -delete; tar -x -C /dst; "
              f"chown -R {UID}:{GID} /dst; find /dst -type d -exec chmod 0500 {{}} +; "
              "find /dst -type f -exec chmod 0400 {} +")
    result = sp.run(["docker", "run", "--rm", "-i", "--network", "none", "--entrypoint", "sh",
                     "--cap-drop", "ALL", "--cap-add", "CHOWN", "--cap-add", "DAC_OVERRIDE", "--cap-add", "FOWNER",
                     "--security-opt", "no-new-privileges", "-v", volume + ":/dst", HELPER_IMAGE, "-c", script],
                    input=buffer.getvalue(), capture_output=True)
    require(result.returncode == 0, "admin volume " + volume + " could not be filled")
    marker.write_text(digest + "\n")
    os.chmod(marker, 0o600)
    log("ADMIN_HQ_VOLUME_UPDATED " + volume)
    return True


def owner_volume(service):
    return "karrygo-admin-hq-" + service


def commands_enabled(values, prefix):
    # Owner command channels need the owner's own authorization-context public
    # keys (admincommand.Runtime refuses to start without them). Those keys
    # are an owner approval key, provisioned by the owner, never generated here.
    return bool(values.get(prefix + "_ADMIN_CONTEXT_KEYS_FILE"))


def write_json(path, data):
    text = json.dumps(data, indent=2, sort_keys=True) + "\n"
    if path.is_file() and path.read_text() == text:
        return False
    tmp = path.with_name("." + path.name + ".tmp")
    tmp.write_text(text)
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)
    return True


def owner_override(service, prefix, values):
    env = {
        prefix + "_ADMIN_RESOURCE_READ_ENABLED": "true",
        prefix + "_ADMIN_RESOURCE_SECRET_FILE": MOUNT + "/resource.key",
        prefix + "_ADMIN_ACCESS_POLICY_FILE": MOUNT + "/policy.json",
        prefix + "_ADMIN_ACCESS_POLICY_KEYS_FILE": MOUNT + "/policy-keys.json",
    }
    if commands_enabled(values, prefix):
        env.update({
            prefix + "_ADMIN_COMMAND_WRITES_ENABLED": "true",
            prefix + "_ADMIN_COMMAND_READBACK_ENABLED": "true",
            prefix + "_ADMIN_COMMAND_WRITE_SECRET_FILE": MOUNT + "/command-write.key",
            prefix + "_ADMIN_COMMAND_READBACK_SECRET_FILE": MOUNT + "/command-readback.key",
        })
    volume = owner_volume(service)
    return {
        "services": {"app": {
            # Mapping form: Compose merges it by key with the service's own
            # networks (karrygo-net and its aliases stay as they are).
            "networks": {NETWORK: {}},
            "volumes": [{"type": "volume", "source": volume, "target": MOUNT, "read_only": True}],
            "environment": env,
        }},
        "networks": {NETWORK: {"external": True, "name": NETWORK}},
        "volumes": {volume: {"external": True, "name": volume}},
    }


def bridge_override(rows):
    env = {flag: "true" for flag in BRIDGE_FLAGS}
    env["ADMIN_ACCESS_POLICY_FILE"] = MOUNT + "/policy.json"
    env["ADMIN_ACCESS_POLICY_KEYS_FILE"] = MOUNT + "/policy-keys.json"
    for service, prefix in OWNERS.items():
        row = rows[service]
        values = {}
        path = ROOT / row["home"] / row["env"]
        if path.is_file():
            values = dotenv(path)
        if values.get("APP_ENV") != "staging":
            continue
        p = "ADMIN_" + prefix
        env[p + "_RESOURCE_READ_ENABLED"] = "true"
        env[p + "_ORIGIN"] = f"http://{row['container']}:{row['port']}"
        env[p + "_RESOURCE_SECRET_FILE"] = f"{MOUNT}/{service}/resource.key"
        if commands_enabled(values, prefix):
            env[p + "_COMMAND_WRITES_ENABLED"] = "true"
            env[p + "_COMMAND_READBACK_ENABLED"] = "true"
            env[p + "_COMMAND_WRITE_SECRET_FILE"] = f"{MOUNT}/{service}/command-write.key"
            env[p + "_COMMAND_READBACK_SECRET_FILE"] = f"{MOUNT}/{service}/command-readback.key"
    return {
        "services": {"app": {
            "networks": {NETWORK: {}},
            "volumes": [{"type": "volume", "source": BRIDGE_VOLUME, "target": MOUNT, "read_only": True}],
            "environment": env,
        }},
        "networks": {NETWORK: {"external": True, "name": NETWORK}},
        "volumes": {BRIDGE_VOLUME: {"external": True, "name": BRIDGE_VOLUME}},
    }


def wait_healthy(name, seconds=180):
    import time
    for _ in range(seconds // 5):
        status = docker("inspect", "-f", "{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}", name).stdout.strip()
        if status in ("healthy", "running"):
            return True
        time.sleep(5)
    return False


def restart_if_running(names):
    """Policies are read at start: restart every running staging consumer."""
    for name in names:
        result = docker("inspect", name)
        if result.returncode:
            require("No such object" in result.stderr or "No such container" in result.stderr,
                    "cannot inspect a staging policy consumer " + name)
            continue
        data = json.loads(result.stdout)[0]
        if not data["State"]["Running"] or not any(
                m.get("Destination") == MOUNT and m.get("Name", "").startswith("karrygo-admin-hq-")
                for m in data["Mounts"]):
            continue
        require("APP_ENV=staging" in data["Config"]["Env"], "refusing to restart non-staging policy consumer " + name)
        require(docker("restart", name).returncode == 0 and wait_healthy(name),
                "policy reload failed on " + name + "; reload stays pending")
        log("ADMIN_HQ_RESTARTED " + name)


# ---------------------------------------------------------------- entry points

def prepare():
    """Everything shared: network, secrets, policy, volumes. Idempotent."""
    require_staging_caller()
    bridge = docker("inspect", "-f", "{{json .NetworkSettings.Networks}}", BRIDGE_CONTAINER)
    if bridge.returncode == 0:
        networks = json.loads(bridge.stdout)
        require(isinstance(networks, dict) and SIGNED_PILOT_NETWORK not in networks,
                "the signed read pilot manages the Bridge policy; nothing changed")
    else:
        # A known absent container is valid during initial staging provisioning.
        require("No such object" in bridge.stderr, "could not verify Bridge policy ownership; nothing changed")
    values, purposes = inputs()
    scope_list = scopes(values)
    rows = register()
    ensure_network()
    base = ensure_secrets()
    ensure_policy(scope_list, purposes)
    policy = (STATE / "policy.json").read_bytes()
    keys = (STATE / "policy-keys.json").read_bytes()
    bridge_files = {"policy.json": policy, "policy-keys.json": keys}
    for owner in OWNERS:
        files = {"policy.json": policy, "policy-keys.json": keys}
        for channel in CHANNELS:
            data = (base / owner / (channel + ".key")).read_bytes()
            files[channel + ".key"] = data
            bridge_files[f"{owner}/{channel}.key"] = data
        sync_volume(owner_volume(owner), files)
    sync_volume(BRIDGE_VOLUME, bridge_files)
    pending = STATE / "policy-reload.pending"
    if pending.exists():
        restart_if_running([BRIDGE_CONTAINER] + [rows[o]["container"] for o in OWNERS])
        pending.unlink()
        log("ADMIN_HQ_POLICY_RELOAD_COMPLETE")
    return rows


def main(argv):
    if len(argv) == 3 and argv[1] == "owner" and argv[2] in OWNERS:
        service, prefix = argv[2], OWNERS[argv[2]]
        rows = register()
        values = owner_env(service, rows)
        prepare()
        path = ROOT / rows[service]["home"] / OVERRIDE
        disabled = path.with_name(path.name + ".disabled")
        if write_json(path, owner_override(service, prefix, values)) or disabled.exists():
            log(f"ADMIN_HQ_OWNER_ENABLED {service} commands={'on' if commands_enabled(values, prefix) else 'off'}")
        else:
            log(f"ADMIN_HQ_OWNER_CURRENT {service}")
        return 0
    if len(argv) == 2 and argv[1] == "bridge":
        env = container_env(BRIDGE_CONTAINER)
        require(env is not None and env.get("APP_ENV") == "staging",
                "the running bridge does not declare APP_ENV=staging; nothing changed")
        rows = prepare()
        changed = write_json(BRIDGE_OVERRIDE, bridge_override(rows))
        log("ADMIN_HQ_BRIDGE_" + ("ENABLED" if changed else "CURRENT"))
        return 0
    print("usage: admin-hq-staging.py owner <service-key> | bridge", file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv))
    except Refused as error:
        print("ADMIN_HQ_STAGING_BLOCKED " + str(error), file=sys.stderr)
        sys.exit(1)
