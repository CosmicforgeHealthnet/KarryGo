"""Acceptance tests for scripts/platform/staging-pairing.sh, focused on KEYGEN.

The script runs on the staging server against /opt/karrygo. Each test runs a
copy whose /opt/karrygo root and apply-env.sh are redirected into a temporary
directory, so the real parsing, refusal, backup and rollback logic is
exercised without a server.
"""

import base64
import os
import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "platform" / "staging-pairing.sh"
MEDIA_VAR = "MEDIA_FILE_PRIVATE_ENCRYPTION_KEYS"


class StagingPairingKeygenTest(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp(prefix="pairing-test-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        opt = self.tmp / "opt"
        self.media_env = opt / "media-file-service" / "media.env"
        self.wallet_env = opt / "payment-wallet-service" / "wallet.env"
        for path, body in ((self.media_env, "APP_ENV=staging\nMEDIA_FILE_PRIVATE_API_ENABLED=true\n"),
                           (self.wallet_env, "APP_ENV=staging\n")):
            path.parent.mkdir(parents=True)
            path.write_text(body)
            path.chmod(0o600)
        self.apply_log = self.tmp / "apply.log"
        self.fail_marker = self.tmp / "fail-service"
        apply = self.tmp / "apply-env.sh"
        apply.write_text(
            "#!/usr/bin/env bash\n"
            f'echo "$1" >> "{self.apply_log}"\n'
            f'if [[ -f "{self.fail_marker}" && "$(cat "{self.fail_marker}")" == "$1" ]]; then\n'
            f'  rm -f "{self.fail_marker}"; exit 1\n'
            "fi\n")
        apply.chmod(0o700)
        script = SCRIPT.read_text()
        script = script.replace("/opt/karrygo/platform/bin/reapply-settings.sh", str(apply))
        script = script.replace("/opt/karrygo/", f"{opt}/")
        self.script = self.tmp / "staging-pairing.sh"
        self.script.write_text(script)

    def run_pairing(self, desired):
        encoded = base64.b64encode(desired.encode()).decode()
        return subprocess.run(["bash", str(self.script), encoded], capture_output=True, text=True)

    def media_value(self):
        for line in self.media_env.read_text().splitlines():
            if line.startswith(MEDIA_VAR + "="):
                return line.split("=", 1)[1]
        return None

    def assert_valid_key(self, value):
        match = re.fullmatch(r"(k[0-9]{8}-[0-9a-f]{4}):([A-Za-z0-9+/=]+)", value or "")
        self.assertIsNotNone(match, "generated key is not keyId:base64")
        self.assertEqual(len(base64.b64decode(match.group(2))), 32)

    def test_generates_once_without_printing_and_never_rotates(self):
        first = self.run_pairing(f"KEYGEN media-file-service {MEDIA_VAR} 32\n")
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        value = self.media_value()
        self.assert_valid_key(value)
        self.assertIn("generated (value not shown)", first.stdout)
        self.assertNotIn(value.split(":", 1)[1], first.stdout + first.stderr)
        self.assertEqual(oct(self.media_env.stat().st_mode & 0o777), "0o600")
        self.assertIn("MEDIA_FILE_PRIVATE_API_ENABLED=true", self.media_env.read_text())

        second = self.run_pairing(f"KEYGEN media-file-service {MEDIA_VAR} 32\n")
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertIn("already present", second.stdout)
        self.assertEqual(self.media_value(), value)
        self.assertNotIn(value.split(":", 1)[1], second.stdout + second.stderr)

    def test_existing_key_is_left_alone(self):
        existing = "k1:" + base64.b64encode(b"\x01" * 32).decode()
        self.media_env.write_text(self.media_env.read_text() + f"{MEDIA_VAR}={existing}\n")
        result = self.run_pairing(f"KEYGEN media-file-service {MEDIA_VAR} 32\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.media_value(), existing)
        self.assertNotIn(existing, result.stdout + result.stderr)

    def test_refuses_unlisted_keygen_lines(self):
        for line in (f"KEYGEN media-file-service {MEDIA_VAR} 16",
                     "KEYGEN media-file-service MEDIA_FILE_DOWNLOAD_SIGNING_SECRET 32",
                     f"KEYGEN payment-wallet-service {MEDIA_VAR} 32",
                     f"KEYGEN media-file-service {MEDIA_VAR}"):
            result = self.run_pairing(line + "\n")
            self.assertNotEqual(result.returncode, 0, line)
            self.assertIn("Refusing unsupported line", result.stdout + result.stderr)
            self.assertIsNone(self.media_value())

    def test_unsafe_settings_file_is_blocked_and_untouched(self):
        self.media_env.chmod(0o644)
        before = self.media_env.read_text()
        result = self.run_pairing(f"KEYGEN media-file-service {MEDIA_VAR} 32\n")
        self.assertIn("BLOCKED: media-file-service", result.stdout)
        self.assertEqual(self.media_env.read_text(), before)
        self.assertEqual(oct(self.media_env.stat().st_mode & 0o777), "0o644")

    def test_rollback_keeps_generated_key_and_restores_other_changes(self):
        # Another touched service fails its health check: every file is
        # restored, but the generated key survives (data may be sealed with it).
        self.fail_marker.write_text("payment-wallet-service")
        result = self.run_pairing(
            f"KEYGEN media-file-service {MEDIA_VAR} 32\n"
            "SET media-file-service MEDIA_FILE_WORKERS_ENABLED=true\n"
            "SET payment-wallet-service PAYMENT_WALLET_FINANCE_OUTBOX_ENABLED=true\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("restoring every touched settings file", result.stdout)
        self.assertIn("kept through the restore (value not shown)", result.stdout)
        value = self.media_value()
        self.assert_valid_key(value)
        self.assertNotIn(value.split(":", 1)[1], result.stdout + result.stderr)
        self.assertNotIn("MEDIA_FILE_WORKERS_ENABLED", self.media_env.read_text())
        self.assertNotIn("PAYMENT_WALLET_FINANCE_OUTBOX_ENABLED", self.wallet_env.read_text())
        self.assertEqual(oct(self.media_env.stat().st_mode & 0o777), "0o600")

    def test_committed_pairings_include_media_keygen(self):
        desired = (ROOT / "deploy" / "platform" / "staging-pairings.txt").read_text()
        self.assertIn(f"KEYGEN media-file-service {MEDIA_VAR} 32", desired.splitlines())
        # The whole committed file parses; services without a settings file
        # here are BLOCKED, and the media key is still generated.
        result = self.run_pairing(desired)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("Refusing", result.stdout + result.stderr)
        self.assert_valid_key(self.media_value())


    def test_verification_allowlist_keeps_existing_callers_and_adds_fleet(self):
        # Staging refused every Fleet company submission (403) because the
        # organization routes check VERIFICATION_COMPLIANCE_ALLOWED_CALLERS
        # and staging listed only vendor-service and admin-backoffice-service.
        desired = (ROOT / "deploy" / "platform" / "staging-pairings.txt").read_text()
        line = [l for l in desired.splitlines()
                if l.startswith("CALLERS verification-compliance-service VERIFICATION_COMPLIANCE_ALLOWED_CALLERS=")]
        self.assertEqual(len(line), 1, "exactly one Verification allowlist line")
        names = set(line[0].split("=", 1)[1].split(","))
        self.assertEqual(names, {"vendor-service", "admin-backoffice-service", "fleet-partner-service"})

        verification_env = self.tmp / "opt" / "verification-service" / "verification.env"
        verification_env.parent.mkdir(parents=True)
        verification_env.write_text("APP_ENV=staging\nVERIFICATION_COMPLIANCE_ALLOWED_CALLERS=vendor-service,admin-backoffice-service\n")
        verification_env.chmod(0o600)
        result = self.run_pairing(line[0] + "\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("VERIFICATION_COMPLIANCE_ALLOWED_CALLERS=vendor-service,admin-backoffice-service,fleet-partner-service",
                      verification_env.read_text().splitlines())

    def test_callers_refuses_unknown_identity(self):
        result = self.run_pairing("CALLERS verification-compliance-service VERIFICATION_COMPLIANCE_ALLOWED_CALLERS=fleet-partner-service,evil-service\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Refusing", result.stdout + result.stderr)


class StagingPairingDispatchTest(unittest.TestCase):
    """Dispatch uses one Fleet secret both ways; Fleet must hold it twice."""

    run_pairing = StagingPairingKeygenTest.run_pairing

    def setUp(self):
        StagingPairingKeygenTest.setUp(self)
        opt = self.tmp / "opt"
        self.fleet_env = opt / "fleet-partner-service" / "fleet.service.env"
        self.dispatch_env = opt / "dispatch-delivery-service" / "dispatch.env"
        for path, body in ((self.fleet_env, "APP_ENV=staging\nFLEET_PARTNER_SERVICE_SECRETS=driver-taxi-service=t1\n"),
                           (self.dispatch_env, "APP_ENV=staging\n")):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(body)
            path.chmod(0o600)

    def values(self, path):
        return dict(l.split("=", 1) for l in path.read_text().splitlines() if "=" in l)

    def test_new_pair_writes_one_secret_to_all_three_settings(self):
        result = self.run_pairing("PAIR driver-dispatch-delivery-service fleet-partner-service\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        fleet, dispatch = self.values(self.fleet_env), self.values(self.dispatch_env)
        secret = dispatch["FLEET_PARTNER_SERVICE_SECRET"]
        entries = dict(e.split("=", 1) for e in fleet["FLEET_PARTNER_SERVICE_SECRETS"].split(","))
        self.assertEqual(entries["driver-dispatch-delivery-service"], secret)
        self.assertEqual(entries["driver-taxi-service"], "t1")
        self.assertEqual(fleet["FLEET_PARTNER_DISPATCH_SERVICE_SECRET"], secret)
        self.assertNotIn(secret, result.stdout + result.stderr)

    def test_existing_pair_only_aligns_the_mirrored_setting(self):
        self.fleet_env.write_text("APP_ENV=staging\nFLEET_PARTNER_SERVICE_SECRETS=driver-dispatch-delivery-service=d1\nFLEET_PARTNER_DISPATCH_SERVICE_SECRET=\n")
        self.dispatch_env.write_text("APP_ENV=staging\nFLEET_PARTNER_SERVICE_SECRET=d1\n")
        result = self.run_pairing("PAIR driver-dispatch-delivery-service fleet-partner-service\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.values(self.dispatch_env)["FLEET_PARTNER_SERVICE_SECRET"], "d1")
        self.assertEqual(self.values(self.fleet_env)["FLEET_PARTNER_DISPATCH_SERVICE_SECRET"], "d1")
        self.assertIn("aligned", result.stdout)

    def test_fully_paired_changes_nothing(self):
        body = "APP_ENV=staging\nFLEET_PARTNER_SERVICE_SECRETS=driver-dispatch-delivery-service=d1\nFLEET_PARTNER_DISPATCH_SERVICE_SECRET=d1\n"
        self.fleet_env.write_text(body)
        self.dispatch_env.write_text("APP_ENV=staging\nFLEET_PARTNER_SERVICE_SECRET=d1\n")
        result = self.run_pairing("PAIR driver-dispatch-delivery-service fleet-partner-service\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("already paired", result.stdout)
        self.assertEqual(self.fleet_env.read_text(), body)


class StagingPairingDispatchCallbackTest(unittest.TestCase):
    """Verification -> Dispatch decision callbacks keep Dispatch's built-in callers."""

    run_pairing = StagingPairingKeygenTest.run_pairing
    PAIR = "PAIR verification-compliance-service driver-dispatch-delivery-service\n"

    def setUp(self):
        StagingPairingKeygenTest.setUp(self)
        opt = self.tmp / "opt"
        self.verification_env = opt / "verification-service" / "verification.env"
        self.dispatch_env = opt / "dispatch-delivery-service" / "dispatch.env"
        for path in (self.verification_env, self.dispatch_env):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("APP_ENV=staging\n")
            path.chmod(0o600)

    def values(self, path):
        return dict(l.split("=", 1) for l in path.read_text().splitlines() if "=" in l)

    def callers(self):
        return dict(e.split("=", 1) for e in self.values(self.dispatch_env)["DISPATCH_SERVICE_SECRETS"].split(","))

    def builtin(self):
        source = (ROOT / "services" / "driver-dispatch-delivery-service" / "internal" / "config" / "config.go").read_text()
        match = re.search(r'getEnv\("DISPATCH_SERVICE_SECRETS", "([^"]*)"\)', source)
        self.assertIsNotNone(match, "Dispatch DISPATCH_SERVICE_SECRETS default not found")
        return dict(e.split("=", 1) for e in match.group(1).split(","))

    def test_builtin_list_in_script_matches_dispatch_code_default(self):
        script = SCRIPT.read_text()
        match = re.search(r'\("driver-dispatch-delivery-service", "DISPATCH_SERVICE_SECRETS"\):\s*"([^"]*)"', script)
        self.assertIsNotNone(match)
        self.assertEqual(dict(e.split("=", 1) for e in match.group(1).split(",")), self.builtin())

    def assert_paired_keeping(self, expected_others, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        callers = self.callers()
        secret = self.values(self.verification_env)["VERIFICATION_COMPLIANCE_DISPATCH_CALLBACK_SECRET"]
        self.assertEqual(callers.pop("verification-compliance-service"), secret)
        self.assertEqual(callers, expected_others)
        self.assertNotIn(secret, result.stdout + result.stderr)
        for value in expected_others.values():
            self.assertNotIn(value, result.stdout + result.stderr)

    def test_absent_list_is_written_out_with_builtin_callers_then_paired(self):
        result = self.run_pairing(self.PAIR)
        self.assertIn("written out explicitly", result.stdout)
        self.assert_paired_keeping(self.builtin(), result)

    def test_empty_list_counts_as_builtin(self):
        self.dispatch_env.write_text("APP_ENV=staging\nDISPATCH_SERVICE_SECRETS=\n")
        self.assert_paired_keeping(self.builtin(), self.run_pairing(self.PAIR))

    def test_explicit_list_is_merged_not_replaced(self):
        self.dispatch_env.write_text("APP_ENV=staging\nDISPATCH_SERVICE_SECRETS=support-dispute-service=s1,admin-backoffice-service=a1\n")
        result = self.run_pairing(self.PAIR)
        self.assertNotIn("written out explicitly", result.stdout)
        self.assert_paired_keeping({"support-dispute-service": "s1", "admin-backoffice-service": "a1"}, result)

    def test_second_run_changes_nothing(self):
        self.assertEqual(self.run_pairing(self.PAIR).returncode, 0)
        before = (self.dispatch_env.read_text(), self.verification_env.read_text())
        result = self.run_pairing(self.PAIR)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("already paired", result.stdout)
        self.assertEqual((self.dispatch_env.read_text(), self.verification_env.read_text()), before)

    def test_committed_pairings_pair_dispatch_callbacks(self):
        lines = (ROOT / "deploy" / "platform" / "staging-pairings.txt").read_text().splitlines()
        self.assertIn(self.PAIR.strip(), lines)
        self.assertIn("URL verification-compliance-service VERIFICATION_COMPLIANCE_DISPATCH_CALLBACK_URL="
                      "http://karrygo-dispatch-delivery-service:8103 requires=driver-dispatch-delivery-service", lines)

    def test_support_explicitly_empty_list_is_still_refused(self):
        support_env = self.tmp / "opt" / "support-dispute-service" / "support.env"
        fleet_env = self.tmp / "opt" / "fleet-partner-service" / "fleet.service.env"
        for path, body in ((support_env, "APP_ENV=staging\nSUPPORT_DISPUTE_SERVICE_SECRETS=\n"), (fleet_env, "APP_ENV=staging\n")):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(body)
            path.chmod(0o600)
        result = self.run_pairing("PAIR fleet-partner-service support-dispute-service\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not set explicitly", result.stdout + result.stderr)
        self.assertEqual(support_env.read_text(), "APP_ENV=staging\nSUPPORT_DISPUTE_SERVICE_SECRETS=\n")


if __name__ == "__main__":
    unittest.main()


class StagingPairingSupportTest(unittest.TestCase):
    """Fleet -> Support/Dispute pairing keeps every existing Support caller."""

    # The KEYGEN harness (redirected root and apply-env.sh), shared without
    # inheriting and so re-running its tests.
    run_pairing = StagingPairingKeygenTest.run_pairing

    def setUp(self):
        StagingPairingKeygenTest.setUp(self)
        opt = self.tmp / "opt"
        self.fleet_env = opt / "fleet-partner-service" / "fleet.service.env"
        self.support_env = opt / "support-dispute-service" / "support.env"
        for path in (self.fleet_env, self.support_env):
            path.parent.mkdir(parents=True, exist_ok=True)
        self.fleet_env.write_text("APP_ENV=staging\n")
        self.fleet_env.chmod(0o600)

    def test_support_pair_adds_fleet_and_keeps_existing_callers(self):
        self.support_env.write_text("APP_ENV=staging\nSUPPORT_DISPUTE_SERVICE_SECRETS=admin-backoffice-service=a1,customer-service=c1\n")
        self.support_env.chmod(0o600)
        result = self.run_pairing("PAIR fleet-partner-service support-dispute-service\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        support = dict(l.split("=", 1) for l in self.support_env.read_text().splitlines() if "=" in l)
        fleet = dict(l.split("=", 1) for l in self.fleet_env.read_text().splitlines() if "=" in l)
        entries = dict(e.split("=", 1) for e in support["SUPPORT_DISPUTE_SERVICE_SECRETS"].split(","))
        self.assertEqual(entries["admin-backoffice-service"], "a1")
        self.assertEqual(entries["customer-service"], "c1")
        self.assertEqual(entries["fleet-partner-service"], fleet["FLEET_PARTNER_SUPPORT_DISPUTE_SERVICE_SECRET"])
        self.assertNotIn(fleet["FLEET_PARTNER_SUPPORT_DISPUTE_SERVICE_SECRET"], result.stdout + result.stderr)

    def test_support_pair_refuses_to_replace_a_built_in_caller_list(self):
        self.support_env.write_text("APP_ENV=staging\n")
        self.support_env.chmod(0o600)
        result = self.run_pairing("PAIR fleet-partner-service support-dispute-service\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not set explicitly", result.stdout + result.stderr)
        self.assertEqual(self.support_env.read_text(), "APP_ENV=staging\n")
        self.assertNotIn("SUPPORT_DISPUTE", self.fleet_env.read_text())


class StagingPairingVendorSupportTest(StagingPairingSupportTest):
    """Commerce refunds can create cases without replacing other callers."""

    def setUp(self):
        super().setUp()
        self.vendor_env = self.tmp / "opt" / "vendor-service" / "vendor.env"
        self.vendor_env.parent.mkdir(parents=True)
        self.vendor_env.write_text("APP_ENV=staging\n")
        self.vendor_env.chmod(0o600)
        self.support_env.write_text("APP_ENV=staging\nSUPPORT_DISPUTE_SERVICE_SECRETS=admin-backoffice-service=a1,customer-service=c1\n")
        self.support_env.chmod(0o600)

    def test_vendor_pair_preserves_callers_and_is_idempotent(self):
        desired = ("PAIR vendor-service support-dispute-service\n"
                   "URL vendor-service VENDOR_SUPPORT_URL=http://karrygo-support-dispute-service:8107 requires=support-dispute-service\n")
        first = self.run_pairing(desired)
        self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
        before = (self.vendor_env.read_text(), self.support_env.read_text())
        vendor = dict(l.split("=", 1) for l in before[0].splitlines() if "=" in l)
        support = dict(l.split("=", 1) for l in before[1].splitlines() if "=" in l)
        callers = dict(e.split("=", 1) for e in support["SUPPORT_DISPUTE_SERVICE_SECRETS"].split(","))
        secret = vendor["VENDOR_SUPPORT_SECRET"]
        self.assertTrue(secret)
        self.assertEqual(callers, {"admin-backoffice-service": "a1", "customer-service": "c1", "vendor-service": secret})
        self.assertEqual(vendor["VENDOR_SUPPORT_URL"], "http://karrygo-support-dispute-service:8107")
        self.assertNotIn(secret, first.stdout + first.stderr)
        second = self.run_pairing(desired)
        self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
        self.assertEqual(before, (self.vendor_env.read_text(), self.support_env.read_text()))

    def test_vendor_pair_rolls_back_both_files_on_unhealthy_runtime(self):
        before = (self.vendor_env.read_text(), self.support_env.read_text())
        self.fail_marker.write_text("vendor-service")
        result = self.run_pairing("PAIR vendor-service support-dispute-service\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("restoring every touched settings file", result.stdout)
        self.assertEqual(before, (self.vendor_env.read_text(), self.support_env.read_text()))

    def test_committed_pairing_uses_special_service_refresh(self):
        desired = (ROOT / "deploy" / "platform" / "staging-pairings.txt").read_text()
        self.assertIn("PAIR vendor-service support-dispute-service", desired.splitlines())
        self.assertIn('apply="${2:-/opt/karrygo/platform/bin/reapply-settings.sh}"', SCRIPT.read_text())

    def test_supplied_refresh_helper_runs_without_executable_bit(self):
        helper = self.tmp / "commit-refresh.sh"
        log = self.tmp / "commit-refresh.log"
        helper.write_text(f'#!/usr/bin/env bash\nprintf "%s\\n" "$1" >> "{log}"\n')
        helper.chmod(0o600)
        desired = base64.b64encode(b"PAIR vendor-service support-dispute-service\n").decode()
        result = subprocess.run(["bash", str(self.script), desired, str(helper)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(set(log.read_text().splitlines()), {"vendor-service", "support-dispute-service"})
        self.assertFalse(self.apply_log.exists())
