#!/usr/bin/python3 -I
"""Root-owned, staging-only consumer of the unprivileged release inbox."""
import argparse
import base64
import datetime
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import sys
import tempfile

RELEASES = Path("/opt/karrygo/releases")
CONFIG = Path("/etc/karryam-admin-lifecycle")
STATE = Path("/var/lib/karryam-admin-lifecycle")
LIB = Path("/usr/local/lib/karryam-admin-lifecycle")
HOST_TOOL = Path("/usr/local/sbin/karryam-admin-lifecycle-host")
SYSTEMD = Path("/etc/systemd/system")
RENEW = "karryam-admin-lifecycle"
UPDATE = RENEW + "-package"
ALERT = RENEW + "-alert.service"
INSTALLED = STATE / "installed-runtime.sha256"
ACCEPTED_RELEASE = STATE / "approved-release.json"
RELEASE_DOMAIN = b"karryam-staging-lifecycle-runtime-v1\n"
TARGETS = {
    "hq-staging-policy": (LIB, 0o755, 64 << 20),
    "promote-karryam-read-policy.py": (LIB, 0o755, 128 << 10),
    "recover-karryam-read-pilot.py": (LIB, 0o755, 128 << 10),
    RENEW + ".service": (SYSTEMD, 0o644, 16384),
    RENEW + ".timer": (SYSTEMD, 0o644, 16384),
    ALERT: (SYSTEMD, 0o644, 16384),
}
UPDATE_UNITS = {
    UPDATE + ".service": f"""[Unit]
Description=Install approved Karryam staging renewal software
After=docker.service

[Service]
Type=oneshot
ExecStart={HOST_TOOL} apply
UMask=0077
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
TimeoutStartSec=10min
""",
    UPDATE + ".timer": f"""[Unit]
Description=Check the staging inbox for approved Karryam renewal software

[Timer]
OnCalendar=*:0/10
OnBootSec=2min
Persistent=true

[Install]
WantedBy=timers.target
""",
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(content):
    return hashlib.sha256(content).hexdigest()


def read_at(parent, name, maximum):
    fd = os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=parent)
    with os.fdopen(fd, "rb") as stream:
        meta = os.fstat(stream.fileno())
        require(stat.S_ISREG(meta.st_mode) and meta.st_size <= maximum, "unexpected file type or size: " + name)
        content = stream.read(maximum + 1)
        require(len(content) <= maximum, "file too large: " + name)
        return content


def protected(path, limit=1 << 20):
    require(path.is_absolute() and path.resolve() == path, "unprotected path: " + str(path))
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW), "rb") as stream:
        meta = os.fstat(stream.fileno())
        require(stat.S_ISREG(meta.st_mode) and meta.st_uid == 0 and not meta.st_mode & 0o022,
                "unprotected root file: " + str(path))
        value = stream.read(limit + 1)
        require(len(value) <= limit, "protected file too large")
        return value


def manifest(raw):
    hashes = {}
    for line in raw.decode("ascii").splitlines():
        match = re.fullmatch(r"([a-f0-9]{64})  ([a-z0-9_.-]+)", line)
        require(match is not None, "invalid runtime manifest")
        checksum, name = match.groups()
        require(name in TARGETS and name not in hashes, "unexpected or repeated runtime file")
        hashes[name] = checksum
    require(hashes.keys() == TARGETS.keys(), "incomplete runtime manifest")
    return hashes


def decode_b64(value):
    require(isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9_-]+", value), "invalid base64url")
    return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))


def verify_release(envelope, expected, accepted, now):
    outer = json.loads(envelope)
    require(set(outer) == {"document", "owner_signature", "reviewer_signature"}, "invalid runtime approval envelope")
    raw = decode_b64(outer["document"])
    doc = json.loads(raw)
    require(set(doc) == {"repository", "environment", "product", "runtime_sha256", "generation", "starts_at", "expires_at"},
            "unknown runtime approval fields")
    generation = doc["generation"]
    require(doc["repository"] == "CosmicforgeHealthnet/KarryGo" and doc["environment"] == "staging" and
            doc["product"] == "karryam" and doc["runtime_sha256"] == expected and
            type(generation) is int and accepted["generation"] < generation <= 2**53,
            "runtime approval scope or generation is invalid")
    start, end = (datetime.datetime.fromisoformat(doc[field]) for field in ("starts_at", "expires_at"))
    require(start.tzinfo is not None and end.tzinfo is not None and start <= now < end and
            end - start <= datetime.timedelta(days=366), "runtime approval has expired or is out of bounds")
    bindings = [("owner.pub", "owner_signature"), ("reviewer.pub", "reviewer_signature")]
    keys = [decode_b64(protected(CONFIG / key).decode("ascii").strip()) for key, _ in bindings]
    require(keys[0] != keys[1] and all(len(key) == 32 for key in keys), "separate runtime approval keys required")
    with tempfile.TemporaryDirectory(dir=STATE) as folder:
        message, key_file, sig_file = (Path(folder) / name for name in ("message", "public.der", "signature"))
        message.write_bytes(RELEASE_DOMAIN + raw)
        for key, (_, field) in zip(keys, bindings):
            signature = decode_b64(outer[field])
            require(len(signature) == 64, "invalid runtime approval signature")
            key_file.write_bytes(bytes.fromhex("302a300506032b6570032100") + key)
            sig_file.write_bytes(signature)
            result = run("/usr/bin/openssl", "pkeyutl", "-verify", "-pubin", "-rawin", "-keyform", "DER",
                         "-inkey", str(key_file), "-in", str(message), "-sigfile", str(sig_file),
                         capture=True, check=False)
            require(result.returncode == 0, "runtime approval signature was refused")
    return {"generation": generation, "runtime_sha256": expected}


def inbox(releases, approved, allow_release=False):
    flags = os.O_DIRECTORY | os.O_RDONLY | os.O_NOFOLLOW
    release_dir = os.open(releases, flags)
    try:
        revision = read_at(release_dir, "karryam-lifecycle-current", 41).decode("ascii").strip()
        require(re.fullmatch(r"[a-f0-9]{40}", revision), "invalid staging release pointer")
        revision_dir = os.open(revision, flags, dir_fd=release_dir)
        try:
            bundle = os.open("lifecycle", flags, dir_fd=revision_dir)
            try:
                require(read_at(bundle, "BUILD_SHA", 41).strip() == revision.encode(), "staging release identity differs")
                raw = read_at(bundle, "runtime.sha256", 2048)
                incoming = digest(raw)
                accepted = {"generation": 0, "runtime_sha256": approved}
                if allow_release and ACCEPTED_RELEASE.exists():
                    accepted = json.loads(protected(ACCEPTED_RELEASE, 2048))
                if incoming != accepted["runtime_sha256"]:
                    require(allow_release, "runtime manifest differs from the root-approved digest")
                    try:
                        envelope = read_at(bundle, "runtime-authorization.json", 16384)
                    except FileNotFoundError as error:
                        raise ValueError("the delivered runtime needs an independent release authorization") from error
                    accepted = verify_release(envelope, incoming, accepted, datetime.datetime.now(datetime.timezone.utc))
                result = {}
                for name, checksum in manifest(raw).items():
                    content = read_at(bundle, name, TARGETS[name][2])
                    require(digest(content) == checksum, "runtime checksum mismatch: " + name)
                    result[name] = content
                return revision, raw, result, accepted
            finally:
                os.close(bundle)
        finally:
            os.close(revision_dir)
    finally:
        os.close(release_dir)


def atomic(path, content, mode=0o600):
    if path.exists() or path.is_symlink():
        meta = path.lstat()
        require(stat.S_ISREG(meta.st_mode) and meta.st_uid == 0 and not meta.st_mode & 0o022,
                "refusing to overwrite an unprotected file: " + str(path))
        if stat.S_IMODE(meta.st_mode) == mode and path.read_bytes() == content:
            return False
    fd, temporary = tempfile.mkstemp(dir=path.parent, prefix=".karryam-lifecycle-")
    try:
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
        fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
        return True
    finally:
        Path(temporary).unlink(missing_ok=True)


def directory(path, mode=0o700):
    path.mkdir(mode=mode, exist_ok=True)
    meta = path.lstat()
    require(path.resolve() == path and stat.S_ISDIR(meta.st_mode) and meta.st_uid == 0 and
            not meta.st_mode & (0o077 if mode == 0o700 else 0o022),
            "unprotected lifecycle directory: " + str(path))


def run(*args, capture=False, check=True):
    return subprocess.run(args, check=check, text=True, capture_output=capture, timeout=360,
                          env={"PATH": "/usr/sbin:/usr/bin:/sbin:/bin", "KARRYGO_DEPLOY_ENVIRONMENT": "staging"})


def systemctl(*args, **kwargs):
    return run("/usr/bin/systemctl", *args, **kwargs)


def module(name, filename):
    spec = importlib.util.spec_from_file_location(name, LIB / filename)
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


def save_json(path, data):
    encoded = (json.dumps(data, sort_keys=True, indent=2) + "\n").encode()
    atomic(path, encoded)


def protected_inputs():
    policy = module("pilot", "recover-karryam-read-pilot.py")
    promoter = module("promoter", "promote-karryam-read-policy.py")
    bridge, variables = policy.inspect(policy.BRIDGE)
    paths = {key: policy.mount_file(bridge, variables[key]) for key in (
        "ADMIN_ACCESS_POLICY_FILE", "ADMIN_ACCESS_POLICY_KEYS_FILE", "ADMIN_TRUST_FILE",
        "ADMIN_TLS_CLIENT_CA_FILE", "ADMIN_TLS_CERT_FILE")}
    current = paths["ADMIN_ACCESS_POLICY_FILE"]
    doc = promoter.policy(current.read_bytes())
    revision, checksum = policy.accepted()
    require(doc["id"] == policy.POLICY and doc["version"] == revision, "mounted and accepted policy differ")
    scope = run(str(LIB / "hq-staging-policy"), "lifecycle-scope", "-policy-file", str(current),
                "-trusted-keys-file", str(paths["ADMIN_ACCESS_POLICY_KEYS_FILE"]),
                "-accepted-checksum", checksum, capture=True).stdout.strip()
    require(re.fullmatch(r"[a-f0-9]{64}", scope), "invalid accepted scope result")
    trust = json.loads(paths["ADMIN_TRUST_FILE"].read_bytes())
    certificates, grants = [], {}
    for name in (policy.APP, policy.WORKER):
        workload, settings = policy.inspect(name)
        require(settings["KARRYAM_BRIDGE_CLIENT_URI"] == trust["workload_uri"] and
                settings["KARRYAM_BRIDGE_AUDIENCE"] == trust["audience"], "unexpected workload trust binding")
        cert = policy.mount_file(workload, settings["KARRYAM_BRIDGE_CLIENT_CERT_FILE"])
        fingerprint = digest(policy.execute("/usr/bin/openssl", "x509", "-in", str(cert), "-outform", "DER"))
        if str(cert) not in certificates:
            certificates.append(str(cert))
        grants[fingerprint] = {"sha256": fingerprint, "uri": trust["workload_uri"],
                               "audience": trust["audience"], "allow_new": False}
    promoter_file = LIB / "promote-karryam-read-policy.py"
    save_json(CONFIG / "approval-inputs.json", {
        "approval": doc["approval_reference"], "policy_id": doc["id"],
        "policy_promoter_sha256": digest(protected(promoter_file)), "scope_sha256": scope,
        "recorded_authorization_ceiling": policy.AUTH_END.isoformat(), "workloads": list(grants.values()),
    })
    print(f"KARRYAM_ACCEPTED_POLICY revision={revision} expires_at={doc['expires_at']}", flush=True)

    renewal, promotion = CONFIG / "renewal.json", CONFIG / "promotion.json"
    if not renewal.exists():
        files = {
            "authorization": "authorization.json", "owner_public_key": "owner.pub",
            "reviewer_public_key": "reviewer.pub", "policy_signer": "policy-signer.key",
            "database_url_file": "bridge-db.dsn",
        }
        missing = [str(CONFIG / name) for name in files.values() if not (CONFIG / name).exists()]
        if missing:
            print("KARRYAM_LIFECYCLE_PENDING_PROTECTED_INPUTS " + " ".join(missing), flush=True)
            return None
        files = {key: str(CONFIG / name) for key, name in files.items()}
        envelope = json.loads(protected(Path(files["authorization"])))
        if not promotion.exists():
            require(envelope["document"].get("bridge_feed_only") is True,
                    "the full owner grant requires the protected promotion.json and owner probe")
            promoter.verify_consumers(doc, {policy.BRIDGE}, bridge_feed_only=True)
            probe = LIB / "recover-karryam-read-pilot.py"
            save_json(promotion, {
                "targets": [{"container": policy.BRIDGE, "source": str(current),
                             "destination": variables["ADMIN_ACCESS_POLICY_FILE"]}],
                "signed_probe": str(probe), "signed_probe_sha256": digest(protected(probe)),
            })
        save_json(renewal, {
            **files, "policy": str(current), "policy_keys": str(paths["ADMIN_ACCESS_POLICY_KEYS_FILE"]),
            "bridge_trust": str(paths["ADMIN_TRUST_FILE"]), "client_ca": str(paths["ADMIN_TLS_CLIENT_CA_FILE"]),
            "server_certificate": str(paths["ADMIN_TLS_CERT_FILE"]), "workload_certificates": certificates,
            "policy_promoter": str(promoter_file), "pending_directory": str(STATE),
        })
    config = json.loads(protected(renewal))
    for name in ("authorization", "owner_public_key", "reviewer_public_key", "policy_signer", "database_url_file"):
        path = Path(config[name])
        require(path.is_relative_to(CONFIG) and not path.stat().st_mode & 0o077,
                "place the protected input under the lifecycle configuration directory: " + name)
        protected(path)
    targets, _ = promoter.check_targets(json.loads(protected(promotion))["targets"])
    paths = sorted({str(path.parent) for path in targets})
    require(all(re.fullmatch(r"/[A-Za-z0-9._/-]+", path) for path in paths), "invalid systemd mount path")
    dropin = SYSTEMD / (RENEW + ".service.d")
    directory(dropin, 0o755)
    changed = atomic(dropin / "20-karryam-policy-mounts.conf",
                     ("[Service]\n" + "".join(f"ReadWritePaths={path}\n" for path in paths)).encode(), 0o644)
    if changed:
        systemctl("daemon-reload")
    return renewal, Path(config["authorization"])


def verify_runtime():
    for name, checksum in manifest(protected(INSTALLED, 2048)).items():
        parent, _, limit = TARGETS[name]
        require(digest(protected(parent / name, limit)) == checksum, "installed runtime checksum mismatch: " + name)


def apply(approved, verify=False):
    revision, raw, files, release = inbox(RELEASES, approved, allow_release=True)
    approved = release["runtime_sha256"]
    previous = digest(protected(INSTALLED, 2048)) if INSTALLED.exists() else ""
    active = systemctl("is-active", "--quiet", RENEW + ".timer", check=False).returncode == 0
    changing = previous != approved
    if previous == approved and active and not verify:
        try:
            verify_runtime()
        except (OSError, ValueError):
            changing = True
        else:
            print(f"KARRYAM_LIFECYCLE_CURRENT {revision}", flush=True)
            return
    if active and changing:
        # Stop just the timer while replacing its files. Never interrupt a running promotion.
        systemctl("stop", RENEW + ".timer")
    condition = systemctl("show", "-p", "ActiveState", "--value", RENEW + ".service", capture=True).stdout.strip()
    if condition not in {"inactive", "failed"}:
        if active and changing:
            systemctl("start", RENEW + ".timer")
        print("KARRYAM_LIFECYCLE_PACKAGE_DEFERRED active renewal", flush=True)
        return
    changed = []
    try:
        for name, content in files.items():
            parent, mode, limit = TARGETS[name]
            destination = parent / name
            old = protected(destination, limit) if destination.exists() else None
            if atomic(destination, content, mode):
                changed.append((destination, old, mode))
        if changed:
            run("/usr/bin/systemd-analyze", "verify", *(str(SYSTEMD / name) for name in files if name.endswith((".service", ".timer"))))
            systemctl("daemon-reload")
        config = protected_inputs()
        if config is None:
            require(not active, "the running lifecycle service lost protected inputs")
            print(f"KARRYAM_LIFECYCLE_SOFTWARE_INSTALLED {revision}", flush=True)
            return
        renewal, authorization = config
        run(str(LIB / "hq-staging-policy"), "lifecycle", "-check-only", "-config", str(renewal))
        expires = json.loads(protected(authorization))["document"]["expires_at"]
        print(f"KARRYAM_LIFECYCLE_AUTHORIZATION_EXPIRES {expires}", flush=True)
        if release["generation"]:
            save_json(ACCEPTED_RELEASE, release)
        atomic(INSTALLED, raw)
    except Exception:
        for destination, old, mode in reversed(changed):
            if old is None:
                destination.unlink()
            else:
                atomic(destination, old, mode)
        if changed:
            systemctl("daemon-reload")
        if active and changing:
            systemctl("start", RENEW + ".timer")
        raise
    systemctl("enable", "--now", RENEW + ".timer")
    if not active:
        systemctl("start", "--no-block", RENEW + ".service")
    print(f"KARRYAM_LIFECYCLE_TIMER_ACTIVE {revision}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("bootstrap", "apply", "check", "verify-runtime"))
    parser.add_argument("--approve-sha256")
    args = parser.parse_args()
    require(os.geteuid() == 0 and socket.gethostname().split(".")[0] == "vmi3171522" and os.uname().machine == "x86_64",
            "only root on the approved x86_64 staging VPS may use the lifecycle bootstrap")
    if args.operation == "verify-runtime":
        require(args.approve_sha256 is None, "only the root bootstrap accepts an approval digest")
        verify_runtime()
        return
    os.umask(0o077)
    for path in (CONFIG, STATE, LIB):
        directory(path)
    with open(STATE / "installer.lock", "a", encoding="utf-8") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        approval = CONFIG / "approved-runtime.sha256"
        if args.operation == "bootstrap":
            require(args.approve_sha256 and re.fullmatch(r"[a-f0-9]{64}", args.approve_sha256), "root-reviewed manifest digest required")
            inbox(RELEASES, args.approve_sha256)
            atomic(HOST_TOOL, Path(__file__).read_bytes(), 0o755)
            dropin = SYSTEMD / (RENEW + ".service.d")
            directory(dropin, 0o755)
            atomic(dropin / "10-runtime-integrity.conf", f"[Service]\nExecStartPre={HOST_TOOL} verify-runtime\n".encode(), 0o644)
            for name, content in UPDATE_UNITS.items():
                atomic(SYSTEMD / name, content.encode(), 0o644)
            atomic(approval, (args.approve_sha256 + "\n").encode())
            systemctl("daemon-reload")
            systemctl("enable", "--now", UPDATE + ".timer")
        else:
            require(args.approve_sha256 is None, "only the root bootstrap accepts an approval digest")
        approved = protected(approval, 65).decode("ascii").strip()
        apply(approved, verify=args.operation == "check")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"KARRYAM_LIFECYCLE_INSTALL_HELD {error}", file=sys.stderr)
        sys.exit(1)
