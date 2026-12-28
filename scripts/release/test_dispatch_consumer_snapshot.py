"""Run the real Dispatch consumer preflight with fault-injected Docker replies."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]


class DispatchConsumerSnapshotTest(unittest.TestCase):
    def check_scenario(self, scenario):
        source = (ROOT / 'deploy/platform/bin/staging-special.sh').read_text(encoding='utf-8')
        match = re.search(r'^assert_no_other_dispatch_consumers\(\) \{\n.*?^\}', source, re.M | re.S)
        self.assertIsNotNone(match)
        fake = r'''
die() { echo "$*" >&2; exit 1; }
SVC_CONTAINER=karrygo-dispatch-delivery-service
docker() {
  if [ "$1" = ps ]; then
    [ "$SCENARIO" != list_error ] || return 2
    if [[ " $* " == *" --filter "* ]]; then
      [ "$SCENARIO" != confirmation_error ] || return 2
      if [ "$SCENARIO" = unreadable ]; then printf 'temporary\n'; fi
    else
      printf '%s\ntemporary\n' "$SVC_CONTAINER"
    fi
    return 0
  fi
  if [ "$1" = inspect ]; then
    case "$SCENARIO" in vanished|unreadable|confirmation_error) return 1;; esac
    if [[ "$*" == *Config.Image* ]]; then
      case "$SCENARIO" in
        unrelated) printf 'vendor-service:abc\n';;
        combined) printf 'ghcr.io/cosmicforgehealthnet/driver-service:abc\n';;
        other_driver) printf 'ghcr.io/cosmicforgehealthnet/driver-taxi-service:abc\n';;
        *) printf 'driver-dispatch-delivery-service:abc\n';;
      esac
    else
      case "$SCENARIO" in stopped_disabled) printf 'false no\n';; stopped_restart) printf 'false always\n';; *) printf 'true always\n';; esac
    fi
    return 0
  fi
  return 99
}
'''
        script = 'set -euo pipefail\n' + fake + '\n' + match.group(0) + '\nassert_no_other_dispatch_consumers\n'
        env = os.environ.copy()
        env['SCENARIO'] = scenario
        bash = os.environ.get('KARRYGO_TEST_BASH') or shutil.which('bash')
        self.assertIsNotNone(bash, 'Bash is required for deployment safety tests')
        return subprocess.run([bash, '-c', script], cwd=ROOT, env=env, capture_output=True, text=True)

    def test_vanished_temporary_container_does_not_block_deploy(self):
        result = self.check_scenario('vanished')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_unrelated_running_container_does_not_block_deploy(self):
        result = self.check_scenario('unrelated')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_stopped_dispatch_without_restart_is_allowed(self):
        result = self.check_scenario('stopped_disabled')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_another_running_or_restartable_dispatch_consumer_is_refused(self):
        for scenario in ['live', 'stopped_restart']:
            with self.subTest(scenario=scenario):
                result = self.check_scenario(scenario)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('another Dispatch consumer can run', result.stderr)

    def test_combined_driver_service_counts_as_a_dispatch_consumer(self):
        # driver-service runs Dispatch inside the same process as taxi and hauling.
        result = self.check_scenario('combined')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('another Dispatch consumer can run', result.stderr)

    def test_other_single_mode_driver_image_is_not_a_dispatch_consumer(self):
        result = self.check_scenario('other_driver')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_inspection_error_for_existing_object_fails_closed(self):
        result = self.check_scenario('unreadable')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('cannot inspect existing container', result.stderr)

    def test_docker_listing_or_absence_confirmation_failure_fails_closed(self):
        for scenario in ['list_error', 'confirmation_error']:
            with self.subTest(scenario=scenario):
                self.assertNotEqual(self.check_scenario(scenario).returncode, 0)
