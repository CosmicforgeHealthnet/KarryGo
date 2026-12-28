"""Static acceptance for the automatic staging deployment path.

The real Docker/PostgreSQL behaviour of the Dispatch forward migration is
exercised by scripts/release/test-dispatch-forward-migrate.sh (its own CI job).
These checks pin the wiring that keeps routine staging releases automatic and
safe: no approval gate, runtime reconciliation, certified Dispatch migrations,
provision hooks for new services and a post-deploy runtime verification.
"""
import importlib.util
import pathlib
import subprocess
import sys
import unittest

import yaml

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORKFLOW = ROOT / ".github/workflows/deploy-staging-auto.yml"
SPECIAL = ROOT / "deploy/platform/bin/staging-special.sh"
FORWARD = ROOT / "deploy/platform/bin/dispatch-forward-migrate.sh"
RECONCILE = ROOT / "deploy/platform/bin/reconcile-staging.py"


def load_reconcile():
    spec = importlib.util.spec_from_file_location("reconcile_staging", RECONCILE)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class AutomaticStagingDeploy(unittest.TestCase):
    def test_push_to_staging_deploys_without_approval(self):
        data = yaml.load(WORKFLOW.read_text(), Loader=yaml.BaseLoader)
        self.assertEqual(data["on"]["push"]["branches"], ["staging"])
        text = WORKFLOW.read_text()
        self.assertNotIn("scripts/release/gate.py", text)
        self.assertNotIn("required_reviewers", text)
        steps = [s.get("name", "") for s in data["jobs"]["deploy"]["steps"]]
        order = [
            "Decide which services to deploy",
            "Early VPS prerequisite check (read only)",
            "Build and push images in parallel (tagged with the commit)",
            "Verify mandatory CI for the exact staging revision",
            "Provision, back up, migrate, deploy and health-check on the server",
            "Verify the whole staging runtime matches this commit",
        ]
        self.assertEqual([s for s in steps if s in order], order)

    def test_runtime_reconciliation_and_probes(self):
        text = WORKFLOW.read_text()
        self.assertIn("deploy/platform/bin/runtime-inventory.sh", text)
        self.assertIn("reconcile-staging.py select", text)
        self.assertIn("reconcile-staging.py probes", text)
        reconcile = load_reconcile()
        probes = dict(reconcile.probes("driver-dispatch-delivery-service"))
        self.assertEqual(probes, {"karrygo-dispatch-delivery-service": "8103"})
        self.assertEqual(reconcile.probes("vendor-service"), [("karrygo-vendor-api-staging", "8112")])

    def test_host_policy_tool_alone_does_not_replace_backoffice(self):
        classifier = ROOT / "deploy/platform/bin/changed-services.py"
        def picked(*paths):
            return subprocess.check_output(
                [sys.executable, str(classifier), "admin-backoffice-service", "customer-service"],
                input="\n".join(paths), text=True, cwd=ROOT,
            ).strip()

        offline = "services/admin-backoffice-service/cmd/hq-staging-policy/lifecycle.go"
        self.assertEqual(picked(offline), "")
        self.assertEqual(picked(offline, "services/admin-backoffice-service/cmd/main.go"), "admin-backoffice-service")
        self.assertEqual(picked(offline, "services/customer-service/cmd/main.go"), "customer-service")

    def test_driver_modes_follow_their_folders_in_driver_service(self):
        # The three modes keep their service keys but live in services/driver-service.
        classifier = ROOT / "deploy/platform/bin/changed-services.py"
        keys = ["driver-taxi-service", "driver-dispatch-delivery-service", "driver-hauling-service"]
        def picked(*paths):
            return subprocess.check_output(
                [sys.executable, str(classifier), *keys], input="\n".join(paths), text=True, cwd=ROOT,
            ).split()

        self.assertEqual(picked("services/driver-service/taxi/internal/features/rides/x.go"), ["driver-taxi-service"])
        self.assertEqual(picked("services/driver-service/dispatch/migrations/000999_x.up.sql"),
                         ["driver-dispatch-delivery-service"])
        self.assertEqual(picked("services/driver-service/hauling/seeds/dev_seed.sql"), ["driver-hauling-service"])
        self.assertEqual(picked("services/driver-service/go.mod"), keys)
        # Files outside every mode's image (no Go toolchain needed for these).
        self.assertEqual(picked("services/driver-service/README.md", "services/driver-service/Dockerfile",
                                "services/driver-service/platform/migrations/001_shared_outboxes.sql"), [])

    def test_dispatch_schema_change_goes_through_certification(self):
        special = SPECIAL.read_text()
        self.assertNotIn("forward migration certification required", special)
        self.assertIn('exec bash "$PLATFORM_DIR/bin/dispatch-forward-migrate.sh" "$image" "$old"', special)
        forward = FORWARD.read_text()
        for marker in ("already-shipped migrations were edited or removed", "rehearsal_migrate=ok",
                       "rehearsal_recovery=ok", "quiesced.dump", "result=RECOVERED", "result=HOLD",
                       "result=COMPLETED", "fence_proof", "--network none"):
            self.assertIn(marker, forward)

    def test_mandatory_ci_runs_the_real_migration_acceptance(self):
        data = yaml.load((ROOT / ".github/workflows/deployment-safety.yml").read_text(), Loader=yaml.BaseLoader)
        job = data["jobs"]["dispatch-forward-migration"]
        self.assertIn("scripts/release/test-dispatch-forward-migrate.sh", str(job["steps"]))

    def test_new_services_are_provisioned_by_hooks(self):
        text = WORKFLOW.read_text()
        self.assertIn('provision/$svc.sh" check', text)
        self.assertIn("provision/$svc.sh' apply", text)
        self.assertIn("provision/$s.sh' wire", text)
        self.assertIn("reapply-settings.sh", text)

    def test_service_local_settings_are_generated_not_overwritten(self):
        text = WORKFLOW.read_text()
        self.assertIn("platform/settings/$svc.sh", text)
        hook = (ROOT / "deploy/platform/settings/driver-dispatch-delivery-service.sh").read_text()
        self.assertIn("ensure_generated_secret \"$SVC_ENV_PATH\" DISPATCH_TRACK_TOKEN_SECRET", hook)
        lib = (ROOT / "deploy/platform/bin/lib.sh").read_text()
        self.assertIn("SETTING_PRESENT", lib)

    def test_changed_settings_hook_selects_its_service(self):
        # A settings hook runs only for services being deployed; a hook change
        # alone must therefore select the service, or the new setting never lands.
        reconcile = load_reconcile()
        import subprocess as sp
        head = sp.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
        observed = {(key, name): head for key in reconcile.candidates() for name in reconcile.targets(key)}
        calls = []
        real = sp.check_output

        def fake(args, **kw):
            if args[:3] == ["git", "diff", "--name-only"]:
                return "deploy/platform/settings/driver-dispatch-delivery-service.sh" + chr(10)
            if len(args) > 1 and str(args[1]).endswith("changed-services.py"):
                calls.append(args)
                return ""
            return real(args, **kw)
        reconcile.subprocess.check_output = fake
        try:
            picked = reconcile.select(observed, list(reconcile.candidates()))
        finally:
            reconcile.subprocess.check_output = real
        self.assertIn("driver-dispatch-delivery-service", picked)
        self.assertNotIn("driver-taxi-service", picked)


if __name__ == "__main__":
    unittest.main()
