import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile
import types
import unittest
from unittest import mock

path = Path(__file__).resolve().parents[2] / "deploy/platform/bin/recover-karryam-read-pilot.py"
spec = importlib.util.spec_from_file_location("read_pilot_recovery", path)
recovery = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"fcntl": types.ModuleType("fcntl")}):
    spec.loader.exec_module(recovery)


class ReadPilotRecoveryTest(unittest.TestCase):
    def test_renewal_probe_requires_accepted_revision_and_both_signed_workloads(self):
        with mock.patch.object(recovery, "inspect") as inspect, \
                mock.patch.object(recovery, "accepted", return_value=(4, "fixture")), \
                mock.patch.object(recovery, "signed_feed") as signed_feed:
            with self.assertRaisesRegex(ValueError, "expected policy revision"):
                recovery.verify_feed_revision(5)
            signed_feed.assert_not_called()
            inspect.reset_mock()
            recovery.verify_feed_revision(4)
            self.assertEqual(inspect.call_args_list, [mock.call(name) for name in (recovery.BRIDGE, recovery.APP, recovery.WORKER)])
            self.assertEqual(signed_feed.call_args_list, [mock.call(recovery.APP), mock.call(recovery.WORKER)])

    def test_explicit_feed_recovery_changes_only_the_bridge_consumer(self):
        feed = {"owner": "admin-backoffice-service", "capability": "hq.events.feed",
                "source_contract": "karryam.admin-events.v1"}
        customer = {"owner": "customer-service", "capability": "customer.resource.read",
                    "source_contract": "customer.admin-read.v1"}
        self.assertEqual(recovery.recovery_owners([feed, customer], True), {feed["owner"]})
        self.assertEqual(recovery.recovery_owners([feed, customer], False), {feed["owner"], customer["owner"]})
        with self.assertRaisesRegex(ValueError, "no Bridge feed rule"):
            recovery.recovery_owners([dict(feed, source_contract="unapproved"), customer], True)
        with self.assertRaisesRegex(ValueError, "unrecognized owner"):
            recovery.recovery_owners([feed, dict(customer, owner="other-product")], True)

    def test_hashes_exact_signed_bytes_in_any_envelope_order(self):
        doc = b'{ "version":4, "name":"\\u0041" }'
        raw = b' {"key_id":"kid","signature":"value", "document": ' + doc + b'}\n'
        decoded, payload, checksum = recovery.parse_policy(raw)
        self.assertEqual(decoded["document"]["name"], "A")
        self.assertEqual(payload, doc)
        self.assertEqual(checksum, hashlib.sha256(doc).hexdigest())
        with self.assertRaisesRegex(ValueError, "duplicate"):
            recovery.parse_policy(b'{"document":{},"signature":"s","key_id":"k","document":{}}')

    @unittest.skipUnless(shutil.which("openssl"), "requires OpenSSL")
    def test_protected_signature_check_refuses_changed_rules(self):
        with tempfile.TemporaryDirectory() as directory:
            scratch = Path(directory)
            key, msg, sig = (scratch / n for n in ("secret.pem", "input", "signature"))
            recovery.execute("openssl", "genpkey", "-algorithm", "Ed25519", "-out", str(key))
            pub = recovery.execute("openssl", "pkey", "-in", str(key), "-pubout", "-outform", "DER")[-32:]
            doc = b'{"version":4,"rules":["approved"]}'
            msg.write_bytes(b"karryam-admin-owner-policy-v1\n" + doc)
            recovery.execute("openssl", "pkeyutl", "-sign", "-rawin", "-inkey", str(key),
                             "-in", str(msg), "-out", str(sig))
            encode = lambda raw: base64.urlsafe_b64encode(raw).decode().rstrip("=")
            envelope = b'{"document":' + doc + b',"key_id":"kid","signature":"' + encode(sig.read_bytes()).encode() + b'"}'
            keys = json.dumps({"kid": encode(pub)})
            verified, checksum = recovery.check_signature(envelope, keys, scratch)
            self.assertEqual(verified["rules"], ["approved"])
            self.assertEqual(checksum, hashlib.sha256(doc).hexdigest())
            with self.assertRaisesRegex(RuntimeError, "openssl"):
                recovery.check_signature(envelope.replace(b'approved', b'widened'), keys, scratch)

    def test_only_approved_lifecycle_fields_may_change(self):
        previous = {"version": 3, "id": recovery.POLICY, "rules": ["a"], "approval_reference": "old"}
        current = dict(previous, version=4, approval_reference=recovery.APPROVAL, expires_at="later")
        self.assertEqual(recovery.stable(current), recovery.stable(previous))
        self.assertNotEqual(recovery.stable(dict(current, rules=["b"])), recovery.stable(previous))
