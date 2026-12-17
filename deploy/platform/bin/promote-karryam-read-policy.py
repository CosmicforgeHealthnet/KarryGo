#!/usr/bin/python3 -I
"""Apply a verified Karryam staging read-policy candidate to exact bind mounts."""
import datetime
import fcntl
import hashlib
import json
import os
import pathlib
import re
import stat
import subprocess
import sys
import tempfile
import time

CONFIG = pathlib.Path("/etc/karryam-admin-lifecycle/promotion.json")
STATE = pathlib.Path("/var/lib/karryam-admin-lifecycle")
JOURNAL = STATE / "pending-policy.json"
LOCK = "/run/lock/cf-product-admin-staging.lock"
BRIDGE = "karrygo-admin-backoffice-service"
OWNER_CONTAINERS = {
    "admin-backoffice-service": BRIDGE,
    "driver-taxi-service": "karrygo-taxi-service",
    "support-dispute-service": "karrygo-support-dispute-service",
    "verification-compliance-service": "karrygo-verification-staging",
    "notification-service": "karrygo-notification-service",
    "vendor-service": "karrygo-vendor-api-staging",
    "referral-service": "karrygo-referral-service",
    "customer-service": "karrygo-customer-service",
    "fleet-partner-service": "karrygo-fleet-partner-api",
    "driver-dispatch-delivery-service": "karrygo-dispatch-delivery-service",
    "driver-hauling-service": "karrygo-hauling-service",
    "payment-wallet-service": "karrygo-payment-wallet-service",
    "pricing-service": "karrygo-pricing-service",
    "partner-web-service": "karrygo-partner-web-service",
    "analytics-service": "karrygo-analytics-service",
}
CONSUMERS = frozenset(OWNER_CONTAINERS.values())
ROOTS = tuple(map(pathlib.Path, ("/opt/karrygo", "/etc/karrygo", "/srv/cosmicforge/staging",
                                "/etc/cosmicforge/staging", "/var/lib/docker/volumes")))
POLICY_ID = "karryam-staging-operations-readonly"


def need(condition, reason):
    if not condition:
        raise ValueError(reason)


def write_atomic(path, data, mode, owner=0, group=0):
    fd, temp = tempfile.mkstemp(prefix=".policy-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            os.fchown(stream.fileno(), owner, group)
            os.fchmod(stream.fileno(), mode)
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp, path)
        flush_directory(path.parent)
    finally:
        pathlib.Path(temp).unlink(missing_ok=True)


def flush_directory(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def root_file(path):
    s = path.lstat()
    need(path.is_absolute() and path.resolve() == path and stat.S_ISREG(s.st_mode)
         and s.st_uid == 0 and not s.st_mode & 0o022, "unprotected lifecycle configuration")
    return path.read_bytes()


def docker(*args):
    return subprocess.check_output(["/usr/bin/docker", *args], stderr=subprocess.DEVNULL, timeout=70)


def check_target(target):
    name, source, destination = target["container"], pathlib.Path(target["source"]), target["destination"]
    path = pathlib.PurePosixPath(destination)
    need(name in CONSUMERS and path.is_absolute() and ".." not in path.parts and path.name.endswith(".json"),
         "unknown Karryam policy consumer or destination")
    need(source.is_absolute() and source.resolve() == source
         and any(source.is_relative_to(root) for root in ROOTS),
         "unapproved Karryam policy path")
    meta = source.lstat()
    need(stat.S_ISREG(meta.st_mode) and not meta.st_mode & 0o022, "unprotected mounted policy path")
    [current] = json.loads(docker("inspect", name))
    need(current["Name"] == "/" + name and current["State"]["Running"]
         and [v for v in current["Config"]["Env"] if v.startswith("APP_ENV=")] == ["APP_ENV=staging"],
         "consumer is not the expected running staging container")
    env = {v.split("=", 1)[1] for v in current["Config"]["Env"]
           if "=" in v and v.split("=", 1)[0].endswith("ADMIN_ACCESS_POLICY_FILE") and v.split("=", 1)[1]}
    need(destination in env, "target is not a configured policy file")
    mounts = sorted((m for m in current["Mounts"] if path.is_relative_to(m["Destination"])),
                    key=lambda m: len(pathlib.PurePosixPath(m["Destination"]).parts), reverse=True)
    need(mounts, "expected policy mount was not found")
    mount = mounts[0]
    need(mount["Type"] in {"bind", "volume"} and not mount["RW"] and
         pathlib.Path(mount["Source"]) / path.relative_to(mount["Destination"]) == source,
         "expected read-only policy mount was not found")
    return source, meta, current["Id"], env


def check_targets(targets):
    files, identities, paths = {}, {}, {}
    for target in targets:
        paths.setdefault(target["container"], set()).add(target["destination"])
    need(sum(map(len, paths.values())) == len(targets), "duplicate policy target")
    for target in targets:
        name = target["container"]
        source, meta, identity, configured_paths = check_target(target)
        need(identities.setdefault(name, identity) == identity, "policy consumer was replaced during verification")
        files[source] = meta
        need(paths[name] == configured_paths,
             "configured targets do not exactly cover a consumer's policy files")
    return files, identities


def policy(raw):
    return json.loads(raw)["document"]


def stable_scope(doc):
    return {k: v for k, v in doc.items() if k not in {"version", "effective_at", "expires_at"}}


def verify_consumers(candidate, names, bridge_feed_only=False):
    owners = {rule["owner"] for rule in candidate["rules"]}
    need(owners <= OWNER_CONTAINERS.keys(), "policy references an unknown Karryam owner")
    expected = {BRIDGE, *(OWNER_CONTAINERS[owner] for owner in owners)}
    if bridge_feed_only:
        need(set(names) == {BRIDGE}, "Bridge feed renewal may only target Backoffice")
        need(any(rule["owner"] == "admin-backoffice-service" and rule.get("capability") == "hq.events.feed"
                 and rule.get("source_contract") == "karryam.admin-events.v1" for rule in candidate["rules"]),
             "policy lacks the signed Backoffice feed rule")
        for name in sorted(expected - {BRIDGE}):
            [current] = json.loads(docker("inspect", name))
            env = [item.split("=", 1) for item in current["Config"]["Env"] if "=" in item]
            need(current["Name"] == "/" + name and [value for key, value in env if key == "APP_ENV"] == ["staging"]
                 and not any(value and key.endswith("_ADMIN_ACCESS_POLICY_FILE") for key, value in env),
                 "an owner has an active policy or an unverifiable staging identity")
        return
    need(set(names) == expected, "configured consumers do not exactly cover the signed policy owners")


def probe(cfg, expected_revision):
    path = pathlib.Path(cfg["signed_probe"])
    need(hashlib.sha256(root_file(path)).hexdigest() == cfg["signed_probe_sha256"], "signed probe hash mismatch")
    subprocess.run([str(path), str(expected_revision)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)


def promote(input_):
    os.umask(0o077)
    authorization = os.environ.get("KARRYAM_RENEWAL_AUTHORIZATION_SHA256", "")
    bridge_feed_only = os.environ.get("KARRYAM_RENEWAL_BRIDGE_FEED_ONLY") == "1"
    need(re.fullmatch(r"[a-f0-9]{64}", authorization), "verified lifecycle authorization required")
    cfg = json.loads(root_file(CONFIG))
    targets = cfg["targets"]
    names = {target["container"] for target in targets}
    need(names <= CONSUMERS and BRIDGE in names,
         "approved Bridge and owner consumers are required")
    files, identities = check_targets(targets)
    if input_ == "--check":
        need(not JOURNAL.exists(), "an interrupted promotion requires recovery")
        installed = next(iter(files)).read_bytes()
        need(all(p.read_bytes() == installed for p in files), "current policy copies do not match")
        baseline = policy(installed)
        need(baseline["id"] == POLICY_ID, "unexpected mounted policy")
        verify_consumers(baseline, names, bridge_feed_only)
        probe(cfg, baseline["version"])
        return
    if input_ == "--resume" and not JOURNAL.exists():
        return
    if JOURNAL.exists():
        need(input_ == "--resume", "resume the pending policy first")
        saved = json.loads(root_file(JOURNAL))
        need(saved["targets"] == targets and saved["authorization"] == authorization
             and saved.get("bridge_feed_only", False) == bridge_feed_only
             and saved["container_ids"] == identities,
             "policy consumer configuration, container identity or authorization changed during promotion")
        raw, old = saved["candidate"].encode(), saved["previous"].encode()
        verify_consumers(policy(raw), names, bridge_feed_only)
    else:
        raw = root_file(pathlib.Path(input_))
        old = next(iter(files)).read_bytes()
        need(all(p.read_bytes() == old for p in files), "current policy copies do not match")
        baseline, candidate = policy(old), policy(raw)
        need(baseline["id"] == POLICY_ID and stable_scope(baseline) == stable_scope(candidate)
             and candidate["version"] == baseline["version"] + 1, "candidate changes policy scope or revision")
        verify_consumers(candidate, names, bridge_feed_only)
        probe(cfg, baseline["version"])
        saved = {"targets": targets, "candidate": raw.decode(), "previous": old.decode(),
                 "authorization": authorization, "bridge_feed_only": bridge_feed_only,
                 "container_ids": identities, "restarted": []}
        write_atomic(JOURNAL, json.dumps(saved).encode(), 0o600)
    end = datetime.datetime.fromisoformat(policy(raw)["expires_at"].replace("Z", "+00:00"))
    need(end > datetime.datetime.now(datetime.timezone.utc), "pending candidate expired")
    need(all(p.read_bytes() in (old, raw) for p in files), "policy advanced outside pending promotion")
    for path, meta in files.items():
        if path.read_bytes() != raw:
            write_atomic(path, raw, stat.S_IMODE(meta.st_mode), meta.st_uid, meta.st_gid)
    # Owners must be ready to accept the new policy before the Bridge loads it.
    for name in sorted(names, key=lambda n: (n == BRIDGE, n)):
        if name in saved["restarted"]:
            continue
        container_id = identities[name]
        docker("restart", container_id)
        for _ in range(24):
            status = docker("inspect", "-f", "{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}", container_id)
            if status.strip() in (b"healthy", b"running"):
                break
            time.sleep(3)
        else:
            raise ValueError("policy consumer failed readiness")
        saved["restarted"].append(name)
        write_atomic(JOURNAL, json.dumps(saved).encode(), 0o600)
    need(check_targets(targets)[1] == identities,
         "policy consumer was replaced during promotion")
    probe(cfg, policy(raw)["version"])
    # Keep a protected previous-policy record for audit and forward recovery.
    archive = STATE / ("applied-policy-" + str(policy(raw)["version"]) + ".json")
    if archive.exists():
        need(root_file(archive) == root_file(JOURNAL), "protected policy audit already has different evidence")
    else:
        os.link(JOURNAL, archive)
    JOURNAL.unlink()
    flush_directory(STATE)


if __name__ == "__main__":
    try:
        need(len(sys.argv) == 2 and os.geteuid() == 0, "root and one candidate, --check or --resume are required")
        if sys.argv[1] == "--resume" and not JOURNAL.exists():
            sys.exit(0)
        with open(LOCK, "a", encoding="utf-8") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            promote(sys.argv[1])
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print("KARRYAM_POLICY_PROMOTION_PENDING", type(error).__name__, file=sys.stderr)
        sys.exit(1)
