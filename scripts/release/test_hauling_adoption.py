"""Exercise the actual staging cutover against an isolated Docker double."""
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "deploy/platform/bin/hauling-staging-adoption.sh"
SHELL = r'''
set -euo pipefail
source "$1"
mode=$2
KARRYGO_DEPLOY_ENVIRONMENT=staging
SVC_CONTAINER=karrygo-hauling-service
SVC_KEY=driver-hauling-service
SVC_RELEASE=release.env
SVC_RELEASE_PREV=previous.env
NEW_RELEASE=release.next
before=$(printf 'a%.0s' {1..40})
after=$(printf 'b%.0s' {1..40})
NEW_IMAGE=ghcr.io/cosmicforgehealthnet/driver-hauling-service:$after
echo "IMAGE=$NEW_IMAGE" > "$NEW_RELEASE"
die() { echo "$*"; exit 1; }
log() { echo "$*"; }
warn() { echo "$*"; }
wait_healthy() { [[ $1 = old || $mode != unhealthy ]]; }
svc_compose() {
  if [[ $1 = config ]]; then return 0; fi
  [[ "$*" = "up -d --no-deps --force-recreate app" ]]
  [[ $mode != create_failure ]] || return 1
  touch candidate
}
docker() {
  case "$1 $2" in
    "container ls")
      if [[ $mode = fresh ]]; then return 0; fi
      if [[ $3 = -aq ]]; then
        if [ -f candidate ]; then echo new; fi
      else echo old; fi ;;
    "image inspect")
      case "$4 $5" in
        *revision*old-image) echo "$before";;
        *revision*new-image) echo "$after";;
        *"$after") echo new-image;;
        *"$before") if [ "$mode" = foreign ]; then echo other; else echo old-image; fi;;
        *) exit 2;;
      esac ;;
    "inspect -f")
      case "$3" in
        *project*) if [[ "$mode" = managed || $4 = new ]]; then echo karrygo-driver-hauling-service; else echo legacy; fi;;
        *service*) echo app;;
        *Networks*) if [ "$mode" = wrong_network ]; then echo no; else echo yes; fi;;
        *Running*) echo true;;
        *RestartPolicy*) echo unless-stopped;;
        *Image*) if [ "$4" = old ]; then echo old-image; else echo new-image; fi;;
        *Id*) echo old;;
        *) exit 2;;
      esac ;;
    *) echo "$*";;
  esac
}
hauling_adopt_if_needed
echo normal
'''


class HaulingAdoption(unittest.TestCase):
    def run_case(self, mode, success):
        with tempfile.TemporaryDirectory() as work:
            r = subprocess.run(["bash", "-c", SHELL, "test", str(SCRIPT), mode],
                               cwd=work, text=True, capture_output=True)
            self.assertEqual(r.returncode == 0, success, r.stdout + r.stderr)
            self.assertEqual(Path(work, "release.env").exists(), mode == "legacy")
            self.assertNotIn("rm ", r.stdout)
            self.assertNotIn("karrygo-hauling-db", r.stdout)
            return r.stdout

    def test_existing_or_new_compose(self):
        for mode in ("fresh", "managed"):
            self.assertEqual(self.run_case(mode, True), "normal\n")

    def test_foreign_owner_refused(self):
        for mode in ("foreign", "wrong_network"):
            self.assertNotIn("stop ", self.run_case(mode, False))

    def test_adopt_without_removal(self):
        out = self.run_case("legacy", True)
        self.assertIn("rename old karrygo-hauling-legacy-old", out)
        self.assertNotIn("start old", out)

    def test_rollback(self):
        for mode in ("unhealthy", "create_failure"):
            out = self.run_case(mode, False)
            self.assertIn("rename old karrygo-hauling-service", out)
            self.assertIn("original hauling app restored", out)
