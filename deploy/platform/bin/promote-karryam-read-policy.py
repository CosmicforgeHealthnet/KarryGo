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
CONSUMERS = {
    BRIDGE, "karrygo-taxi-service", "karrygo-support-dispute-service",
    "karrygo-verification-staging", "karrygo-notification-service",
}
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
    need(name in CONSUMERS and destination.startswith("/run/") and pathlib.Path(destination).name.endswith(".json"),
         "unknown Karryam policy consumer or destination")
    need(source.is_absolute() and source.resolve() == source
         and (source.is_relative_to("/opt/karrygo") or source.is_relative_to("/srv/cosmicforge/staging")),
         "unapproved Karryam policy path")
    meta = source.lstat()
    need(stat.S_ISREG(meta.st_mode) and not meta.st_mode & 0o022, "unprotected mounted policy path")
    [current] = json.loads(docker("inspect", name))
    need(current["Name"] == "/" + name and current["State"]["Running"]
         and [v for v in current["Config"]["Env"] if v.startswith("APP_ENV=")] == ["APP_ENV=staging"],
         "consumer is not the expected running staging container")
    need(any(m["Type"] == "bind" and not m["RW"] and m["Source"] == str(source) and m["Destination"] == destination
             for m in current["Mounts"]), "expected read-only policy mount was not found")
    return source, meta, current['Id']


def policy(raw):
    return json.loads(raw)["document"]


def stable_scope(doc):
    return {k: v for k, v in doc.items() if k not in {"version", "effective_at", "expires_at"}}


def probe(cfg, expected_revision):
    path = pathlib.Path(cfg["signed_probe"])
    need(hashlib.sha256(root_file(path)).hexdigest() == cfg["signed_probe_sha256"], "signed probe hash mismatch")
    subprocess.run([str(path), str(expected_revision)], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)


def promote(input_):
    os.umask(0o077)
    authorization = os.environ.get("KARRYAM_RENEWAL_AUTHORIZATION_SHA256", "")
    need(re.fullmatch(r"[a-f0-9]{64}", authorization), "verified lifecycle authorization required")
    cfg = json.loads(root_file(CONFIG))
    targets = cfg["targets"]
    names = [target["container"] for target in targets]
    need(len(names) == len(set(names)) and BRIDGE in names and len(names) >= 2,
         "approved Bridge and owner consumers are required")
    mounts = [check_target(target) for target in targets]
    files = {path: meta for path, meta, _ in mounts}
    identities = {name: mount[2] for name, mount in zip(names, mounts, strict=True)}
    if input_ == "--resume" and not JOURNAL.exists():
        return
    if JOURNAL.exists():
        need(input_ == "--resume", "resume the pending policy first")
        saved = json.loads(root_file(JOURNAL))
        need(saved["targets"] == targets and saved["authorization"] == authorization
             and saved["container_ids"] == identities,
             "policy consumer configuration, container identity or authorization changed during promotion")
        raw, old = saved["candidate"].encode(), saved["previous"].encode()
    else:
        raw = root_file(pathlib.Path(input_))
        old = next(iter(files)).read_bytes()
        need(all(p.read_bytes() == old for p in files), "current policy copies do not match")
        baseline, candidate = policy(old), policy(raw)
        need(baseline["id"] == POLICY_ID and stable_scope(baseline) == stable_scope(candidate)
             and candidate["version"] == baseline["version"] + 1, "candidate changes policy scope or revision")
        probe(cfg, baseline["version"])
        saved = {"targets": targets, "candidate": raw.decode(), "previous": old.decode(),
                 "authorization": authorization, "container_ids": identities, "restarted": []}
        write_atomic(JOURNAL, json.dumps(saved).encode(), 0o600)
    end = datetime.datetime.fromisoformat(policy(raw)["expires_at"].replace("Z", "+00:00"))
    need(end > datetime.datetime.now(datetime.timezone.utc), "pending candidate expired")
    need(all(p.read_bytes() in (old, raw) for p in files), "policy advanced outside pending promotion")
    for path, meta in files.items():
        if path.read_bytes() != raw:
            write_atomic(path, raw, stat.S_IMODE(meta.st_mode), meta.st_uid, meta.st_gid)
    # Owners must be ready to accept the new policy before the Bridge loads it.
    for name in sorted(names, key=lambda n: n == BRIDGE):
        if name in saved["restarted"]:
            continue
        container_id = identities[name]
        docker("restart", container_id)
        for _ in range(24):
            status = docker("inspect", "-f", "{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}", container_id)
            if status.strip() == b"healthy":
                break
            time.sleep(3)
        else:
            raise ValueError("policy consumer failed readiness")
        saved["restarted"].append(name)
        write_atomic(JOURNAL, json.dumps(saved).encode(), 0o600)
    need([check_target(target)[2] for target in targets] == list(identities.values()),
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
        need(len(sys.argv) == 2 and os.geteuid() == 0, "root and one candidate or --resume are required")
        if sys.argv[1] == "--resume" and not JOURNAL.exists():
            sys.exit(0)
        with open(LOCK, "a", encoding="utf-8") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            promote(sys.argv[1])
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print("KARRYAM_POLICY_PROMOTION_PENDING", type(error).__name__, file=sys.stderr)
        sys.exit(1)
