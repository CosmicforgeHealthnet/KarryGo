import base64
import datetime
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from types import ModuleType
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "karryam_lifecycle_installer", ROOT / "deploy/platform/bin/bootstrap-admin-lifecycle.py"
)
installer = importlib.util.module_from_spec(spec)
if os.name == "posix":
    spec.loader.exec_module(installer)
else:
    with patch.dict(sys.modules, {"fcntl": ModuleType("fcntl")}):
        spec.loader.exec_module(installer)


def checksum(data):
    return hashlib.sha256(data).hexdigest()


class LifecycleInboxTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.releases = Path(scratch.name)
        self.revision = "a" * 40
        self.bundle = self.releases / self.revision / "lifecycle"
        self.bundle.mkdir(parents=True)
        (self.releases / "karryam-lifecycle-current").write_text(self.revision + "\n")
        (self.bundle / "BUILD_SHA").write_text(self.revision + "\n")
        self.files = {name: name.encode() for name in installer.TARGETS}
        for name, content in self.files.items():
            (self.bundle / name).write_bytes(content)
        self.runtime = "".join(f"{checksum(content)}  {name}\n" for name, content in self.files.items()).encode()
        (self.bundle / "runtime.sha256").write_bytes(self.runtime)

    @unittest.skipUnless(os.name == "posix", "requires Linux inbox filesystem operations")
    def test_consumes_only_root_approved_runtime(self):
        signed = {"generation": 0, "runtime_sha256": checksum(self.runtime)}
        self.assertEqual(installer.inbox(self.releases, checksum(self.runtime)), (self.revision, self.runtime, self.files, signed))
        with self.assertRaisesRegex(ValueError, "root-approved"):
            installer.inbox(self.releases, "b" * 64)

    @unittest.skipUnless(os.name == "posix", "requires Linux inbox filesystem operations")
    def test_rejects_wrong_release_and_changed_executable(self):
        (self.bundle / "BUILD_SHA").write_text("b" * 40 + "\n")
        with self.assertRaisesRegex(ValueError, "release identity"):
            installer.inbox(self.releases, checksum(self.runtime))
        (self.bundle / "BUILD_SHA").write_text(self.revision + "\n")
        (self.bundle / "hq-staging-policy").write_bytes(b"changed")
        with self.assertRaisesRegex(ValueError, "checksum mismatch"):
            installer.inbox(self.releases, checksum(self.runtime))

    @unittest.skipUnless(os.name == "posix", "requires Linux inbox filesystem operations")
    def test_rejects_symlink_from_deploy_inbox(self):
        target = self.bundle / "hq-staging-policy"
        source = self.releases / "test-binary"
        source.write_bytes(target.read_bytes())
        target.unlink()
        try:
            target.symlink_to(source)
        except OSError:
            self.skipTest("symlinks are unavailable")
        with self.assertRaises(OSError):
            installer.inbox(self.releases, checksum(self.runtime))

    def test_rejects_extra_duplicate_and_partial_runtime(self):
        for raw in (
            self.runtime + b"0" * 64 + b"  sshd.service\n",
            self.runtime + self.runtime.splitlines()[0] + b"\n",
            b"",
        ):
            with self.assertRaises(ValueError):
                installer.manifest(raw)

    def test_prestart_rejects_partially_updated_software(self):
        untouched = {installer.INSTALLED: self.runtime}
        untouched.update({parent / name: self.files[name] for name, (parent, _, _) in installer.TARGETS.items()})
        with patch.object(installer, "protected", side_effect=lambda path, _: untouched[path]):
            installer.verify_runtime()
            untouched[installer.LIB / "hq-staging-policy"] = b"interrupted update"
            with self.assertRaisesRegex(ValueError, "installed runtime checksum mismatch"):
                installer.verify_runtime()

    def test_both_timers_are_persistent_and_boot_enabled(self):
        renewal = (ROOT / "deploy/platform/systemd/karryam-admin-lifecycle.timer").read_text()
        updater = installer.UPDATE_UNITS[installer.UPDATE + ".timer"]
        for definition in (renewal, updater):
            self.assertIn("Persistent=true", definition)
            self.assertIn("WantedBy=timers.target", definition)

    def test_updater_units_pass_systemd_validation(self):
        verifier = shutil.which("systemd-analyze")
        if not verifier:
            self.skipTest("requires Linux systemd-analyze")
        rendered = []
        for name, definition in installer.UPDATE_UNITS.items():
            path = self.releases / name
            path.write_text(re.sub(r"^ExecStart=.*$", "ExecStart=/usr/bin/true", definition, flags=re.M))
            rendered.append(str(path))
        subprocess.run([verifier, "verify", *rendered], check=True)

    def test_lifecycle_scope_keeps_mixed_application_releases_in_the_normal_plan(self):
        workflow = (ROOT / ".github/workflows/deploy-staging-auto.yml").read_text()
        line = next(line for line in workflow.splitlines() if "! grep -Ev '^(" in line and "bootstrap-admin-lifecycle" in line)
        allowed = re.compile(line.split("'")[1])
        lifecycle = [
            "deploy/platform/bin/bootstrap-admin-lifecycle.py",
            "services/admin-backoffice-service/cmd/hq-staging-policy/lifecycle.go",
            "deploy/platform/systemd/karryam-admin-lifecycle-runtime-authorization.json",
        ]
        self.assertTrue(all(allowed.fullmatch(path) for path in lifecycle))
        self.assertFalse(all(allowed.fullmatch(path) for path in lifecycle + [
            "services/admin-backoffice-service/internal/config/config.go",
        ]))
        self.assertFalse(allowed.fullmatch("services/verification-compliance-service/go.mod"))

    def test_only_new_in_scope_dual_signed_runtime_is_approved(self):
        openssl = shutil.which("openssl")
        if not openssl:
            self.skipTest("requires OpenSSL")
        now = datetime.datetime(2026, 12, 18, tzinfo=datetime.timezone.utc)
        document = {
            "repository": "CosmicforgeHealthnet/KarryGo", "environment": "staging", "product": "karryam",
            "runtime_sha256": checksum(self.runtime), "generation": 2,
            "starts_at": "2026-12-17T00:00:00Z", "expires_at": "2027-01-01T00:00:00Z",
        }
        raw = json.dumps(document).encode()
        encode = lambda data: base64.urlsafe_b64encode(data).rstrip(b"=")
        approvals = {"document": encode(raw).decode()}
        public = {}
        payload = self.releases / "payload"
        payload.write_bytes(installer.RELEASE_DOMAIN + raw)
        for role in ("owner", "reviewer"):
            secret = self.releases / (role + ".key")
            subprocess.run([openssl, "genpkey", "-algorithm", "Ed25519", "-out", str(secret)], check=True)
            der = subprocess.check_output([openssl, "pkey", "-in", str(secret), "-pubout", "-outform", "DER"])
            public[role + ".pub"] = encode(der[-32:])
            signature = subprocess.check_output(
                [openssl, "pkeyutl", "-sign", "-rawin", "-inkey", str(secret), "-in", str(payload)]
            )
            approvals[role + "_signature"] = encode(signature).decode()

        def verify_binary(_, *args, capture, check):
            return subprocess.run([openssl, *args], capture_output=capture, check=check)

        previous = {"generation": 1, "runtime_sha256": "b" * 64}
        with patch.object(installer, "protected", side_effect=lambda path: public[path.name]), \
                patch.object(installer, "STATE", self.releases), patch.object(installer, "run", side_effect=verify_binary):
            result = installer.verify_release(json.dumps(approvals), document["runtime_sha256"], previous, now)
            self.assertEqual(result["generation"], 2)
            with self.assertRaisesRegex(ValueError, "generation"):
                installer.verify_release(json.dumps(approvals), document["runtime_sha256"], result, now)
            with self.assertRaisesRegex(ValueError, "scope"):
                installer.verify_release(json.dumps(approvals), "f" * 64, previous, now)
            with self.assertRaisesRegex(ValueError, "expired"):
                installer.verify_release(json.dumps(approvals), document["runtime_sha256"], previous, now + datetime.timedelta(days=30))
            approvals["reviewer_signature"] = approvals["owner_signature"]
            with self.assertRaisesRegex(ValueError, "signature"):
                installer.verify_release(json.dumps(approvals), document["runtime_sha256"], previous, now)


if __name__ == "__main__":
    unittest.main()
