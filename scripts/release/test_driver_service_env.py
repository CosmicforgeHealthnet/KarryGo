"""Tests for deploy/platform/bin/driver-service-env.py.

    python3 scripts/release/test_driver_service_env.py
"""
import importlib.util
import os
import re
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "deploy/platform/bin/driver-service-env.py"
spec = importlib.util.spec_from_file_location("driver_service_env", SCRIPT)
env = importlib.util.module_from_spec(spec)
spec.loader.exec_module(env)


class Combine(unittest.TestCase):
    def run_script(self, taxi, dispatch, hauling):
        with tempfile.TemporaryDirectory() as d:
            paths = []
            for name, body in (("taxi", taxi), ("dispatch", dispatch), ("hauling", hauling)):
                p = Path(d, name + ".env")
                p.write_text(body)
                paths.append(str(p))
            out = Path(d, "modes.env")
            result = subprocess.run([sys.executable, str(SCRIPT), str(out), *paths], capture_output=True, text=True)
            text = out.read_text() if out.exists() else ""
            mode = stat.S_IMODE(os.stat(out).st_mode) if out.exists() else None
            return result, text, mode

    def test_prefixed_settings_pass_through_and_shared_keys_get_the_mode_prefix(self):
        result, text, mode = self.run_script(
            "APP_ENV=staging\nTAXI_DATABASE_URL=postgres://t\nHANDOVER_CODE_SECRET=taxi-secret\nHTTP_ADDR=:8102\n",
            "# comment\nAPP_ENV=staging\nDISPATCH_DELIVERY_DATABASE_URL=postgres://d\nHANDOVER_CODE_SECRET=dispatch-secret\n",
            "APP_ENV=staging\nHAULING_DATABASE_URL=postgres://h\nFLEET_PARTNER_SERVICE_URL=http://fleet:8113\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = set(text.splitlines())
        for want in ("APP_ENV=staging", "TAXI_DATABASE_URL=postgres://t", "DISPATCH_DELIVERY_DATABASE_URL=postgres://d",
                     "HAULING_DATABASE_URL=postgres://h", "TAXI_HANDOVER_CODE_SECRET=taxi-secret",
                     "DISPATCH_HANDOVER_CODE_SECRET=dispatch-secret", "HAULING_FLEET_PARTNER_SERVICE_URL=http://fleet:8113"):
            self.assertIn(want, lines)
        self.assertEqual(text.count("APP_ENV="), 1)
        self.assertNotIn("HTTP_ADDR", text)
        self.assertNotIn("\nHANDOVER_CODE_SECRET=", "\n" + text)
        self.assertEqual(mode, 0o600)
        self.assertNotIn("secret", result.stdout)

    def test_a_setting_that_differs_between_modes_is_refused_without_printing_values(self):
        result, text, _ = self.run_script("APP_ENV=staging\nSMTP_PASSWORD=one-value\n", "APP_ENV=staging\nSMTP_PASSWORD=other-value\n", "APP_ENV=staging\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SMTP_PASSWORD", result.stderr)
        self.assertNotIn("one-value", result.stderr + result.stdout)
        self.assertNotIn("other-value", result.stderr + result.stdout)
        self.assertEqual(text, "")

    def test_different_app_env_is_refused(self):
        result, _, _ = self.run_script("APP_ENV=staging\n", "APP_ENV=production\n", "APP_ENV=staging\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("APP_ENV", result.stderr)

    def test_a_malformed_line_is_refused(self):
        result, _, _ = self.run_script("APP_ENV=staging\nnot a setting\n", "", "")
        self.assertNotEqual(result.returncode, 0)

    def test_values_are_copied_byte_for_byte(self):
        value = "postgres://u:p%40ss@db:5432/x?sslmode=disable&options=-c%20search_path%3Dtaxi"
        result, text, _ = self.run_script(f"TAXI_DATABASE_URL={value}\nQUOTED=\"a b\"\n", "QUOTED=\"a b\"\n", "")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"TAXI_DATABASE_URL={value}", text.splitlines())
        self.assertIn('QUOTED="a b"', text.splitlines())

    def test_shared_keys_match_the_go_program(self):
        source = (ROOT / "services/driver-service/internal/modhost/env.go").read_text()
        block = re.search(r"var SharedKeys = \[\]string\{(.*?)\}", source, re.S).group(1)
        go_keys = tuple(re.findall(r'"([A-Z0-9_]+)"', block))
        self.assertEqual(go_keys, env.SHARED_KEYS)


if __name__ == "__main__":
    unittest.main()
