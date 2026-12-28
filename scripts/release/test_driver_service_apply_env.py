"""bin/apply-env.sh after the driver-service cutover.

Runs the real apply-env.sh, lib.sh and settings/driver-service.sh against a
temporary copy of deploy/platform with a fake docker. Once driver-service has
replaced the three single-mode rows in services.tsv, a settings change for a
mode (a pairing writing taxi.env, for example) must rebuild modes.env and
recreate driver-service; it must never start the old container next to it.
"""
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
OLD = ("driver-taxi-service", "driver-dispatch-delivery-service", "driver-hauling-service")
DRIVER_ROW = ("driver-service | services/driver-service/Dockerfile | driver-service | "
              "karrygo-driver-service | 8117 | driver.env | builtin | -\n")

FAKE_DOCKER = """#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$DOCKER_LOG"
case "$1" in
  compose) exit 0 ;;
  inspect) printf 'healthy\\n'; exit 0 ;;
esac
exit 0
"""

# GNU stat, as on the server (macOS ships BSD stat without -c).
FAKE_STAT = """#!/usr/bin/env python3
import os, pwd, sys
fmt, path = sys.argv[2], sys.argv[3]
st = os.stat(path)
print(oct(st.st_mode & 0o777)[2:] if fmt == '%a' else pwd.getpwuid(st.st_uid).pw_name)
"""


class DriverServiceApplyEnvTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="driver-apply-env-"))
        self.addCleanup(shutil.rmtree, self.tmp)
        self.platform = self.tmp / "platform"
        shutil.copytree(ROOT / "deploy/platform", self.platform,
                        ignore=shutil.ignore_patterns("._*", "__pycache__"))
        self.root = self.tmp / "opt"
        files = {
            "taxi-service/taxi.env": "APP_ENV=staging\nHTTP_ADDR=:8102\nTAXI_MIGRATION=true\n",
            "dispatch-delivery-service/dispatch.env": "APP_ENV=staging\nHTTP_ADDR=:8103\n",
            "hauling-service/hauling.env": "APP_ENV=staging\nHTTP_ADDR=:8104\n",
            "driver-service/driver.env": "APP_ENV=staging\n",
            "driver-service/db.env": "POSTGRES_PASSWORD=x\n",
            "driver-service/release.env": "IMAGE=ghcr.io/cosmicforgehealthnet/driver-service:" + "a" * 40 + "\n",
            "taxi-service/db.env": "POSTGRES_PASSWORD=x\n",
            "taxi-service/release.env": "IMAGE=ghcr.io/cosmicforgehealthnet/driver-taxi-service:" + "b" * 40 + "\n",
        }
        for name, body in files.items():
            path = self.root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(body)
            path.chmod(0o600)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        for name, body in (("docker", FAKE_DOCKER), ("stat", FAKE_STAT)):
            (self.bin / name).write_text(body)
            (self.bin / name).chmod(0o755)
        self.log = self.tmp / "docker.log"

    def registry(self, cut_over):
        path = self.platform / "services.tsv"
        lines = path.read_text().splitlines(keepends=True)
        if cut_over:
            lines = [l for l in lines if l.split("|")[0].strip() not in OLD]
            lines.append(DRIVER_ROW)
        path.write_text("".join(lines))

    def apply(self, key):
        env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}", DOCKER_LOG=str(self.log),
                   KARRYGO_ROOT=str(self.root), PLATFORM_DIR=str(self.platform))
        bash = os.environ.get("KARRYGO_TEST_BASH") or shutil.which("bash")
        return subprocess.run([bash, str(self.platform / "bin/apply-env.sh"), key],
                              env=env, capture_output=True, text=True)

    def compose_calls(self):
        if not self.log.exists():
            return []
        return [l for l in self.log.read_text().splitlines() if l.startswith("compose -")]

    def test_after_cutover_a_mode_change_recreates_driver_service(self):
        self.registry(cut_over=True)
        result = self.apply("driver-taxi-service")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.compose_calls()
        self.assertTrue(calls, "driver-service was not recreated")
        for call in calls:
            self.assertIn("compose/driver-service.yml", call)
            self.assertNotIn("driver-taxi-service.yml", call)
        modes = self.root / "driver-service/modes.env"
        self.assertTrue(modes.exists(), "modes.env was not rebuilt")
        self.assertEqual(stat.S_IMODE(modes.stat().st_mode), 0o600)
        self.assertIn("TAXI_MIGRATION=true", modes.read_text())
        self.assertNotIn("HTTP_ADDR=", modes.read_text())

    def test_before_cutover_the_old_container_is_recreated(self):
        self.registry(cut_over=False)
        result = self.apply("driver-taxi-service")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.compose_calls()
        self.assertTrue(calls)
        for call in calls:
            self.assertIn("compose/driver-taxi-service.yml", call)
        self.assertFalse((self.root / "driver-service/modes.env").exists())


if __name__ == "__main__":
    unittest.main()
