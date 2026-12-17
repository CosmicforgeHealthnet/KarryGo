import importlib.util
import json
import pathlib
import sys
import tempfile
import types
import unittest
from unittest import mock

path = pathlib.Path(__file__).resolve().parents[2] / "deploy/platform/bin/promote-karryam-read-policy.py"
spec = importlib.util.spec_from_file_location("policy_promotion", path)
promotion = importlib.util.module_from_spec(spec)
with mock.patch.dict(sys.modules, {"fcntl": types.ModuleType("fcntl")}):
    spec.loader.exec_module(promotion)


class KarryamPolicyMountTest(unittest.TestCase):
    def test_resolves_only_the_innermost_readonly_configured_policy_mount(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory).resolve()
            source = root / "policy.json"
            source.write_text("{}")
            source.chmod(0o444)
            service = "karrygo-payment-wallet-service"
            destination = "/run/karryam/policy.json"
            container = {
                "Name": "/" + service, "State": {"Running": True}, "Id": "wallet-id",
                "Config": {"Env": ["APP_ENV=staging", "WALLET_ADMIN_ACCESS_POLICY_FILE=" + destination]},
                "Mounts": [{"Type": "volume", "RW": False, "Source": str(root), "Destination": "/run/karryam"}],
            }
            target = {"container": service, "source": str(source), "destination": destination}
            with mock.patch.object(promotion, "ROOTS", (root,)), \
                    mock.patch.object(promotion, "docker", side_effect=lambda *_: json.dumps([container])):
                path, _, identity, paths = promotion.check_target(target)
                self.assertEqual((path, identity, paths), (source, "wallet-id", {destination}))
                container["Mounts"].append({"Type": "bind", "RW": True, "Source": str(source), "Destination": destination})
                with self.assertRaisesRegex(ValueError, "read-only"):
                    promotion.check_target(target)


class KarryamPolicyPromotionTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = pathlib.Path(directory.name)
        self.owner = self.root / "owner.json"
        self.bridge = self.root / "bridge.json"
        self.candidate = self.root / "candidate.json"
        self.journal = self.root / "pending.json"
        self.owner_service = "karrygo-taxi-service"
        self.targets = [{"container": self.owner_service, "source": str(self.owner), "destination": "/run/owner.json"},
                        {"container": promotion.BRIDGE, "source": str(self.bridge), "destination": "/run/bridge.json"}]
        cfg = self.root / "config"
        cfg.write_text(json.dumps({"targets": self.targets}))
        doc = {"id": promotion.POLICY_ID, "version": 3, "expires_at": "2099-01-01T00:00:00Z",
               "rules": [{"owner": "driver-taxi-service", "purpose": "approved"}]}
        for mounted in [self.owner, self.bridge]:
            mounted.write_text(json.dumps({"document": doc}))
        doc["version"] = 4
        self.candidate.write_text(json.dumps({"document": doc}))
        self.probe = mock.Mock()
        self.docker = mock.Mock(return_value=b"healthy")
        for patch in (
            mock.patch.object(promotion, "root_file", pathlib.Path.read_bytes),
            mock.patch.object(promotion, "check_target", lambda t: (pathlib.Path(t["source"]), pathlib.Path(t["source"]).stat(),
                                                                    "id-" + t["container"], {t["destination"]})),
            mock.patch.object(promotion, "write_atomic", lambda p, b, *_: p.write_bytes(b)),
            mock.patch.object(promotion, "flush_directory"),
            mock.patch.object(promotion, "STATE", self.root),
            mock.patch.object(promotion, "CONFIG", cfg),
            mock.patch.object(promotion, "JOURNAL", self.journal),
            mock.patch.object(promotion, "docker", self.docker),
            mock.patch.object(promotion, "probe", self.probe),
            mock.patch.dict(promotion.os.environ, {"KARRYAM_RENEWAL_AUTHORIZATION_SHA256": "a" * 64}),
        ):
            patch.start()
            self.addCleanup(patch.stop)

    def test_resume_reuses_candidate_and_does_not_restart_completed_owner(self):
        def stop_in_bridge(*args):
            if args == ("restart", "id-" + promotion.BRIDGE):
                raise OSError("interrupted")
            return b"healthy"

        self.docker.side_effect = stop_in_bridge
        with self.assertRaises(OSError):
            promotion.promote(str(self.candidate))
        self.assertTrue(self.journal.exists())
        self.docker.reset_mock(side_effect=True)
        promotion.promote("--resume")
        self.docker.assert_any_call("restart", "id-" + promotion.BRIDGE)
        self.assertNotIn(mock.call("restart", "id-" + self.owner_service), self.docker.call_args_list)
        self.assertFalse(self.journal.exists())
        self.assertEqual(self.bridge.read_bytes(), self.candidate.read_bytes())
        self.assertEqual(self.owner.read_bytes(), self.candidate.read_bytes())
        self.probe.assert_called_with(mock.ANY, 4)

    def test_scope_change_is_refused_before_any_mutation(self):
        value = json.loads(self.candidate.read_text())
        value["document"]["rules"].append("unapproved")
        self.candidate.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "scope"):
            promotion.promote(str(self.candidate))
        self.assertFalse(self.journal.exists())
        self.docker.assert_not_called()
        self.probe.assert_not_called()

    def test_commissioning_checks_all_consumers_with_no_restart_or_policy_write(self):
        baseline = self.bridge.read_bytes()
        promotion.promote("--check")
        self.probe.assert_called_once_with(mock.ANY, 3)
        self.docker.assert_not_called()
        self.assertEqual(self.bridge.read_bytes(), baseline)
        self.assertEqual(self.owner.read_bytes(), baseline)
        self.assertFalse(self.journal.exists())
        self.journal.touch()
        with self.assertRaisesRegex(ValueError, "interrupted promotion"):
            promotion.promote("--check")
        self.docker.assert_not_called()

    def test_explicit_feed_mode_refuses_to_leave_an_enrolled_owner_behind(self):
        baseline = json.loads(self.bridge.read_text())["document"]
        baseline["rules"].append({"owner": "admin-backoffice-service", "capability": "hq.events.feed",
                                  "source_contract": "karryam.admin-events.v1"})
        owner = {"Name": "/" + self.owner_service, "Config": {"Env": ["APP_ENV=staging"]}}
        self.docker.side_effect = lambda *_: json.dumps([owner])
        promotion.verify_consumers(baseline, {promotion.BRIDGE}, bridge_feed_only=True)
        with self.assertRaisesRegex(ValueError, "may only target"):
            promotion.verify_consumers(baseline, {promotion.BRIDGE, self.owner_service}, bridge_feed_only=True)
        owner["Config"]["Env"].append("TAXI_ADMIN_ACCESS_POLICY_FILE=/run/approved.json")
        with self.assertRaisesRegex(ValueError, "an owner has an active policy"):
            promotion.verify_consumers(baseline, {promotion.BRIDGE}, bridge_feed_only=True)
        owner["Config"]["Env"].pop()
        owner["Config"]["Env"].append("APP_ENV=production")
        with self.assertRaisesRegex(ValueError, "unverifiable staging identity"):
            promotion.verify_consumers(baseline, {promotion.BRIDGE}, bridge_feed_only=True)
        self.assertNotIn(mock.call("restart", "id-" + self.owner_service), self.docker.call_args_list)

    def test_refuses_a_protected_policy_when_its_owner_mount_is_missing(self):
        for path in (self.owner, self.bridge, self.candidate):
            value = json.loads(path.read_text())
            value["document"]["rules"].append({"owner": "payment-wallet-service", "purpose": "approved"})
            path.write_text(json.dumps(value))
        with self.assertRaisesRegex(ValueError, "exactly cover"):
            promotion.promote(str(self.candidate))
        self.assertFalse(self.journal.exists())
        self.docker.assert_not_called()
        self.probe.assert_not_called()

    def test_changed_authorization_holds_pending_promotion(self):
        self.docker.side_effect = OSError("interrupted")
        with self.assertRaises(OSError):
            promotion.promote(str(self.candidate))
        with mock.patch.dict(promotion.os.environ, {"KARRYAM_RENEWAL_AUTHORIZATION_SHA256": "b" * 64}):
            with self.assertRaisesRegex(ValueError, "authorization changed"):
                promotion.promote("--resume")
        self.assertTrue(self.journal.exists())

    def test_replacement_during_interruption_holds_pending_promotion(self):
        self.docker.side_effect = OSError("interrupted")
        with self.assertRaises(OSError):
            promotion.promote(str(self.candidate))
        with mock.patch.object(promotion, "check_target", lambda t: (
            pathlib.Path(t["source"]), pathlib.Path(t["source"]).stat(), "replaced-" + t["container"], {t["destination"]}
        )):
            with self.assertRaisesRegex(ValueError, "identity"):
                promotion.promote("--resume")
        self.assertTrue(self.journal.exists())
