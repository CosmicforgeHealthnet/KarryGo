#!/usr/bin/python3 -I
"""Verify the signed staging feed or recover the accepted Karryam read pilot v3 to v4."""
import argparse
import base64
import datetime as dt
import fcntl
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import socket
import stat
import subprocess
import tempfile
import time

UTC = dt.timezone.utc
HOST = "vmi3171522"
BRIDGE = "karrygo-admin-backoffice-service"
DB = "karrygo-admin-db"
APP = "cf-product-admin-staging-karryam-admin-1"
WORKER = "cf-product-admin-staging-karryam-admin-worker-1"
PRINCIPAL = "cosmicforge-hq-karryam-admin"
POLICY = "karryam-staging-operations-readonly"
APPROVAL = "CF-KARRYAM-STAGING-RENEWAL-20261209-001"
AUTH_END = dt.datetime.fromisoformat("2027-12-09T23:59:59+00:00")
OWNER_CONTAINERS = {
    "admin-backoffice-service": BRIDGE, "driver-taxi-service": "karrygo-taxi-service",
    "support-dispute-service": "karrygo-support-dispute-service",
    "verification-compliance-service": "karrygo-verification-staging",
    "notification-service": "karrygo-notification-service",
    "vendor-service": "karrygo-vendor-api-staging", "referral-service": "karrygo-referral-service",
    "customer-service": "karrygo-customer-service", "fleet-partner-service": "karrygo-fleet-partner-api",
    "driver-dispatch-delivery-service": "karrygo-dispatch-delivery-service",
    "driver-hauling-service": "karrygo-hauling-service",
    "payment-wallet-service": "karrygo-payment-wallet-service",
    "pricing-service": "karrygo-pricing-service", "partner-web-service": "karrygo-partner-web-service",
    "analytics-service": "karrygo-analytics-service",
}
ROOTS = tuple(Path(p) for p in ("/opt/karrygo", "/etc/karrygo", "/srv/cosmicforge/staging",
                                "/etc/cosmicforge/staging", "/var/lib/docker/volumes"))


def need(ok, message):
    if not ok:
        raise ValueError(message)


def execute(*argv, data=None, timeout=25):
    result = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
    if result.returncode:
        # Docker/psql may include configuration in stderr. Keep it private.
        raise RuntimeError("protected command failed: " + argv[0])
    return result.stdout


def docker(*args, **kwargs):
    return execute("docker", *args, **kwargs)


def inspect(name):
    [item] = json.loads(docker("inspect", name))
    env = dict(s.split("=", 1) for s in item["Config"]["Env"] if "=" in s)
    kind = env.get("KARRYAM_ADMIN_ENVIRONMENT") if name in (APP, WORKER) else env.get("APP_ENV")
    labels = item["Config"].get("Labels") or {}
    need(item["Name"] == "/" + name and kind == "staging", "unexpected staging identity: " + name)
    if name in (APP, WORKER):
        need(labels.get("com.docker.compose.project") == "cf-product-admin-staging", "unexpected HQ Compose project")
    return item, env


def unique_keys(pairs):
    item = {}
    for key, value in pairs:
        need(key not in item, "duplicate JSON key")
        item[key] = value
    return item


def parse_policy(raw):
    text = raw.decode("utf-8")
    decoder = json.JSONDecoder(object_pairs_hook=unique_keys)
    outer = decoder.decode(text)
    need(set(outer) == {"document", "key_id", "signature"}, "invalid policy envelope")
    offset = text.index("{") + 1
    for _ in outer:
        match = re.match(r"[\s,]*", text[offset:])
        key, end = decoder.raw_decode(text, offset + match.end())
        separator = re.match(r"\s*:\s*", text[end:])
        start = end + separator.end()
        _, offset = decoder.raw_decode(text, start)
        if key == "document":
            signed = text[start:offset].encode()
            break
    return outer, signed, hashlib.sha256(signed).hexdigest()


def stable(document):
    return {k: v for k, v in document.items() if k not in {"version", "effective_at", "expires_at", "approval_reference"}}


def unpack(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def check_signature(raw, keys, scratch):
    envelope, signed, digest = parse_policy(raw)
    key = unpack(json.loads(keys)[envelope["key_id"]])
    signature = unpack(envelope["signature"])
    need(len(key) == 32 and len(signature) == 64, "invalid signed policy")
    pub, payload, sig = (scratch / n for n in ("verify-key.der", "verify-policy", "verify-signature"))
    pub.write_bytes(bytes.fromhex("302a300506032b6570032100") + key)
    payload.write_bytes(b"karryam-admin-owner-policy-v1\n" + signed)
    sig.write_bytes(signature)
    execute("openssl", "pkeyutl", "-verify", "-pubin", "-keyform", "DER", "-inkey", str(pub),
            "-rawin", "-in", str(payload), "-sigfile", str(sig))
    return envelope["document"], digest


def mount_file(item, in_container):
    path = PurePosixPath(in_container)
    need(path.is_absolute() and ".." not in path.parts, "invalid mounted policy path")
    matches = [m for m in item["Mounts"] if m["Type"] in {"bind", "volume"}
               and path.is_relative_to(PurePosixPath(m["Destination"]))]
    need(matches, "missing policy mount")
    mount = max(matches, key=lambda m: len(m["Destination"]))
    host_path = Path(mount["Source"]) / path.relative_to(PurePosixPath(mount["Destination"]))
    need(not mount["RW"] and host_path.resolve() == host_path and any(host_path.is_relative_to(p) for p in ROOTS),
         "policy is not on an approved read-only mount")
    meta = host_path.lstat()
    need(stat.S_ISREG(meta.st_mode) and not meta.st_mode & 0o022, "unexpected policy file permissions")
    return host_path


def sql(text, **values):
    return docker("exec", "-i", DB, "sh", "-ec",
                  'exec psql -X -qAt -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}" -v ON_ERROR_STOP=1 "$@"',
                  "psql", *[x for k, v in values.items() for x in ("-v", f"{k}={v}")],
                  "-f", "-", data=text.encode(), timeout=45).decode().strip()


def accepted():
    version, digest = sql("SELECT version || ' ' || checksum FROM admin_policy_revisions WHERE policy_id = 'karryam-staging-operations-readonly';").split()
    return int(version), digest


def replace(path, raw, meta=None):
    fd, tmp = tempfile.mkstemp(prefix=".karryam-policy-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            if meta:
                os.fchown(stream.fileno(), meta.st_uid, meta.st_gid)
                os.fchmod(stream.fileno(), stat.S_IMODE(meta.st_mode))
            stream.write(raw)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, path)
        fd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)
    finally:
        Path(tmp).unlink(missing_ok=True)


def enroll(certificate, trust, ca, scratch, policy_end):
    cert_file, ca_file = scratch / "client.pem", scratch / "client-ca.pem"
    cert_file.write_bytes(certificate)
    ca_file.write_bytes(ca)
    execute("openssl", "verify", "-purpose", "sslclient", "-CAfile", str(ca_file),
            "-untrusted", str(cert_file), str(cert_file))
    sans = execute("openssl", "x509", "-in", str(cert_file), "-noout", "-ext", "subjectAltName").decode()
    need(re.findall(r"URI:([^,\s]+)", sans) == [trust["workload_uri"]], "certificate URI does not match signed trust")
    der = execute("openssl", "x509", "-in", str(cert_file), "-outform", "DER")
    end = execute("openssl", "x509", "-in", str(cert_file), "-noout", "-enddate").decode().split("=", 1)[1].strip()
    cert_end = dt.datetime.strptime(end, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=UTC)
    return hashlib.sha256(der).hexdigest(), min(cert_end, policy_end, AUTH_END)


def write_enrollment(fingerprint, end, trust):
    result = sql(r"""
BEGIN;
WITH changed AS (
  INSERT INTO admin_remote_principals AS p
    (principal, certificate_sha256, workload_uri, product, audience, expires_at)
  SELECT 'cosmicforge-hq-karryam-admin', :'fp', :'uri', 'karryam', :'audience', :'expiry'::timestamptz
  WHERE :'expiry'::timestamptz > now()
  ON CONFLICT (principal, certificate_sha256) DO UPDATE SET expires_at = EXCLUDED.expires_at
  WHERE p.revoked_at IS NULL AND p.product = 'karryam'
    AND p.workload_uri = EXCLUDED.workload_uri AND p.audience = EXCLUDED.audience
    AND p.expires_at <= now()
  RETURNING certificate_sha256
)
INSERT INTO admin_audit_entries
  (correlation_id,product,principal,staff_ref,permission,policy_version,target_service,target_ref,
   request_type,market,organization,reason_code,outcome,source_version,operation_status,evidence_ref)
SELECT gen_random_uuid(),'karryam','cosmicforge-hq-karryam-admin','karryam-staging-operator',
       'bridge.workload.renew','4','admin-backoffice-service',certificate_sha256,
       'credential_lifecycle','system','system','AUTHORIZED_RENEWAL','SUCCESS',4,'workload_enrolled',
       'CF-KARRYAM-STAGING-RENEWAL-20261209-001'
FROM changed;
SELECT expires_at AS confirmed_until FROM admin_remote_principals
 WHERE principal = 'cosmicforge-hq-karryam-admin' AND certificate_sha256 = :'fp'
   AND product = 'karryam' AND revoked_at IS NULL AND workload_uri = :'uri' AND audience = :'audience'
   AND expires_at > now() AND expires_at <= :'expiry'::timestamptz
\gset
COMMIT;
\echo :confirmed_until
""", fp=fingerprint, uri=trust["workload_uri"], audience=trust["audience"], expiry=end.isoformat())
    print("KARRYAM_WORKLOAD_ENROLLED until=" + result, flush=True)


def signed_feed(name):
    source = """
const {randomUUID}=require('node:crypto');
const {loadConfig}=require('./src/config');
const {createBridgeClient}=require('./src/bridge/client');
(async()=>{
 const c=loadConfig(), f=c.feed;
 if(c.environment!=='staging'||!c.enabled||!c.bridge.enabled||!f.enabled||!f.scopes.length) throw Error();
 const client=createBridgeClient(c.bridge), now=Date.now();
 for(const x of f.scopes) {
   const {market,organization,zone,tenant}=x;
   const staff={sub:f.subject,role:f.role,sessionId:'feed-'+randomUUID(),authTime:Math.floor(now/1000),
      acr:f.acr,workload:true,market,organization,zone,tenant};
   await client.call('hq.events.feed',{staff,query:{market,organization,zone,tenant,purpose:f.purpose,
       start:new Date(now-86400000).toISOString(),end:new Date(now).toISOString(),limit:1}});
 }
})().catch(e=>{ const code=e && e.category; console.error(/^[A-Z_]{1,60}$/.test(code)?code:'UNVERIFIED');process.exitCode=1; });
"""
    docker("exec", name, "node", "-e", source, timeout=70)
    print("KARRYAM_SIGNED_FEED_PASS " + name, flush=True)


def recovery_owners(rules, bridge_feed_only):
    named_owners = {r["owner"] for r in rules}
    need(named_owners <= OWNER_CONTAINERS.keys(), "policy references an unrecognized owner")
    if bridge_feed_only:
        need(any(r["owner"] == "admin-backoffice-service" and r["capability"] == "hq.events.feed"
                 and r["source_contract"] == "karryam.admin-events.v1" for r in rules),
             "approved policy has no Bridge feed rule")
        return {"admin-backoffice-service"}
    return named_owners | {"admin-backoffice-service"}


def recover(candidate_path, bridge_feed_only=False):
    raw = candidate_path.read_bytes()
    candidate = parse_policy(raw)[0]["document"]
    now = dt.datetime.now(UTC)
    end = dt.datetime.fromisoformat(candidate["expires_at"].replace("Z", "+00:00"))
    begin = dt.datetime.fromisoformat(candidate["effective_at"].replace("Z", "+00:00"))
    need(candidate["id"] == POLICY and candidate["version"] == 4 and len(candidate["rules"]) == 55
         and candidate["approval_reference"] == APPROVAL and begin <= now < end <= AUTH_END,
         "candidate does not match the approved revision 4")
    journal_name = "protected-bridge-feed-promotion-v4.json" if bridge_feed_only else "protected-promotion-v4.json"
    journal = candidate_path.parent / journal_name
    previous = candidate_path.parent / "protected-policy-before-v4.json"
    (bridge, env) = inspect(BRIDGE)
    owners = recovery_owners(candidate["rules"], bridge_feed_only)
    targets = {}
    with tempfile.TemporaryDirectory(dir=candidate_path.parent) as tmp:
        scratch = Path(tmp)
        for owner in sorted(owners):
            name = OWNER_CONTAINERS[owner]
            item, target_env = inspect(name)
            variables = [k for k, v in target_env.items() if k.endswith("ADMIN_ACCESS_POLICY_FILE") and v]
            need(variables, "missing pilot policy on owner: " + name)
            for variable in variables:
                dest = target_env[variable]
                path = mount_file(item, dest)
                keys = docker("exec", name, "cat", target_env[variable.replace("POLICY_FILE", "POLICY_KEYS_FILE")])
                doc, digest = check_signature(raw, keys, scratch)
                need(doc == candidate, "candidate differs across trust roots")
                targets.setdefault(name, {"id": item["Id"], "files": []})["files"].append(str(path))
        (bridge_path,) = map(Path, targets[BRIDGE]["files"])
        baseline_raw = previous.read_bytes() if previous.exists() else bridge_path.read_bytes()
        baseline, baseline_digest = check_signature(
            baseline_raw, docker("exec", BRIDGE, "cat", env["ADMIN_ACCESS_POLICY_KEYS_FILE"]), scratch)
        need(baseline["version"] == 3 and stable(baseline) == stable(candidate),
             "revision 4 must preserve all accepted revision 3 data and rules")
        need(accepted() in ((3, baseline_digest), (4, digest)), "database did not accept the expected policy lineage")

        trust = json.loads(docker("exec", BRIDGE, "cat", env["ADMIN_TRUST_FILE"]))
        ca = docker("exec", BRIDGE, "cat", env["ADMIN_TLS_CLIENT_CA_FILE"])
        grants = {}
        for workload in (APP, WORKER):
            _, settings = inspect(workload)
            need(settings["KARRYAM_BRIDGE_CLIENT_URI"] == trust["workload_uri"] and
                 settings["KARRYAM_BRIDGE_AUDIENCE"] == trust["audience"], "unexpected configured workload trust binding")
            cert = docker("exec", workload, "cat", settings["KARRYAM_BRIDGE_CLIENT_CERT_FILE"])
            fingerprint, expiry = enroll(cert, trust, ca, scratch, end)
            grants[fingerprint] = expiry

        if not previous.exists():
            replace(previous, baseline_raw)
        if journal.exists():
            state = json.loads(journal.read_text())
            need(state["digest"] == digest and state["targets"] == targets, "policy, mounts or containers changed during recovery")
        else:
            state = {"digest": digest, "targets": targets, "restarted": []}
            replace(journal, json.dumps(state).encode())
        for fingerprint, expiry in grants.items():
            write_enrollment(fingerprint, expiry, trust)
        files = {Path(p) for target in targets.values() for p in target["files"]}
        need(all(p.read_bytes() in (baseline_raw, raw) for p in files), "mounted files changed outside recovery")
        for path in files:
            if path.read_bytes() != raw:
                replace(path, raw, path.stat())
        for name in sorted(targets, key=lambda n: n == BRIDGE):
            if name in state["restarted"]:
                continue
            current, _ = inspect(name)
            cid = targets[name]["id"]
            need(current["Id"] == cid, "consumer was replaced during recovery")
            docker("restart", cid, timeout=75)
            for _ in range(40):
                current, _ = inspect(name)
                status = current["State"]
                need(current["Id"] == cid, "consumer was replaced during recovery")
                if status["Running"] and status.get("Health", {}).get("Status", "running") in ("running", "healthy"):
                    break
                time.sleep(3)
            else:
                raise RuntimeError("consumer did not recover: " + name)
            state["restarted"].append(name)
            replace(journal, json.dumps(state).encode())
        need(accepted() == (4, digest), "Bridge has not accepted signed revision 4")
        print("KARRYAM_POLICY_ACCEPTED revision=4", flush=True)
        for name in (APP, WORKER):
            signed_feed(name)
        if bridge_feed_only:
            print("KARRYAM_BRIDGE_FEED_RECOVERY_PASS", flush=True)
        else:
            print("KARRYAM_READ_PILOT_RECOVERY_PASS", flush=True)


def verify_feed_revision(revision):
    inspect(BRIDGE)
    need(accepted()[0] == revision, "Bridge has not accepted the expected policy revision")
    for name in (APP, WORKER):
        inspect(name)
        signed_feed(name)


def main():
    os.umask(0o077)
    need(os.geteuid() == 0 and socket.gethostname().split(".")[0] == HOST, "requires root on the approved staging VPS")
    # The lifecycle promoter invokes the signed probe with only the expected revision.
    if len(os.sys.argv) == 2 and re.fullmatch(r"[1-9][0-9]{0,18}", os.sys.argv[1]):
        verify_feed_revision(int(os.sys.argv[1]))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bridge-feed-only", action="store_true",
                        help="renew the Bridge policy and verify its feed while owner services await enrollment")
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    file = args.candidate
    need(file.is_absolute() and file.resolve() == file and file.is_relative_to("/root")
         and file.stat().st_uid == 0 and not file.stat().st_mode & 0o077
         and not file.parent.stat().st_mode & 0o077, "candidate directory and file must be private")
    with open("/run/lock/cf-product-admin-staging.lock", "a", encoding="utf-8") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        recover(file, bridge_feed_only=args.bridge_feed_only)


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, ValueError, KeyError, subprocess.SubprocessError) as error:
        raise SystemExit("KARRYAM_RECOVERY_HELD: " + str(error))
