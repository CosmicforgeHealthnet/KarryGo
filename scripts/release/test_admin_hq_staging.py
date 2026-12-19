"""Staging-only HQ control of KarryAm (owner decision 2026-12-05).

Proves the admin back office can be switched on for STAGING ONLY while every
production rule stays exactly as strict as before:

  * check-admin-disabled.py refuses enabled Admin flags unless both the
    pipeline and the settings file say staging (analytics: always refused);
  * admin-auto-deploy.py accepts the staging override (one volume, one
    internal network, ADMIN_* rollout changes) only on staging, and refuses
    the same change everywhere else;
  * admin-hq-staging.py never replaces a secret or key, never prints one,
    builds overrides only from the fixed owner table and refuses a missing or
    wildcard scope with a clear message.
"""
import base64
import contextlib
import importlib.util
import io
import json
import os
import re
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / "deploy" / "platform" / "bin"


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, BIN / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


gate = load("admin_gate", "check-admin-disabled.py")
auto = load("admin_auto", "admin-auto-deploy.py")
hq = load("admin_hq", "admin-hq-staging.py")


class GateTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.env = Path(self.dir.name) / "owner.env"

    def tearDown(self):
        self.dir.cleanup()

    def write(self, text):
        self.env.write_text(text)

    def test_production_is_unchanged(self):
        self.write("APP_ENV=production\nTAXI_ADMIN_READ_ENABLED=false\nCUSTOMER_ADMIN_RESOURCE_READ_ENABLED=\n")
        for environment in ("", "production", "staging"):
            gate.check(self.env, environment)
        self.write("APP_ENV=production\nTAXI_ADMIN_READ_ENABLED=true\n")
        for environment in ("", "production", "staging", "STAGING"):
            with self.subTest(environment=environment), self.assertRaises(ValueError):
                gate.check(self.env, environment)

    def test_staging_needs_both_pipeline_and_file(self):
        enabled = "CUSTOMER_ADMIN_RESOURCE_READ_ENABLED=true\nADMIN_REMOTE_ENABLED=true\n"
        self.write("APP_ENV=staging\n" + enabled)
        gate.check(self.env, "staging")
        with self.assertRaises(ValueError):
            gate.check(self.env, "")          # manual / release bundle
        for header in ("", "APP_ENV=production\n", "APP_ENV=staging\nAPP_ENV=staging\n", "APP_ENV=stagingx\n"):
            self.write(header + enabled)
            with self.subTest(header=header), self.assertRaises(ValueError):
                gate.check(self.env, "staging")

    def test_environment_comes_from_the_pipeline_variable(self):
        self.write("APP_ENV=staging\nTAXI_ADMIN_READ_ENABLED=true\n")
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": "staging"}):
            gate.check(self.env)
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": ""}), self.assertRaises(ValueError):
            gate.check(self.env)

    def test_analytics_stays_blocked_on_staging(self):
        self.write("APP_ENV=staging\nADMIN_ANALYTICS_READ_ENABLED=true\n")
        with self.assertRaises(ValueError):
            gate.check(self.env, "staging")

    def test_staging_override_is_checked_by_the_same_rule(self):
        override = Path(self.dir.name) / gate.OVERRIDE_NAME
        override.write_text(json.dumps({"services": {"app": {"environment": {"TAXI_ADMIN_RESOURCE_READ_ENABLED": "true"}}}}))
        self.write("APP_ENV=production\n")
        with self.assertRaises(ValueError):
            gate.check(self.env, "staging")
        self.write("APP_ENV=staging\n")
        gate.check(self.env, "staging")
        with self.assertRaises(ValueError):
            gate.check(self.env, "")

    def test_values_are_never_printed(self):
        self.write("APP_ENV=production\nTAXI_ADMIN_READ_ENABLED=very-secret-value\n")
        with self.assertRaises(ValueError) as caught:
            gate.check(self.env, "staging")
        self.assertNotIn("very-secret-value", str(caught.exception))


def bridge_container(app_env="staging", extra_mounts=(), networks=("karrygo-admin-backoffice-service_admin-private",), env=None):
    mounts = [{"Type": "bind", "RW": False, "Source": "/opt/karrygo/admin-backoffice-service/secrets/trust.json",
               "Destination": "/run/admin-secrets/trust.json"}] + list(extra_mounts)
    values = {"APP_ENV": app_env, "ADMIN_TLS_ADDR": ":8110", "ADMIN_REMOTE_ENABLED": "false"}
    values.update(env or {})
    return {"Config": {"Env": [k + "=" + v for k, v in values.items()]}, "Mounts": mounts,
            "NetworkSettings": {"Networks": {n: {} for n in networks}},
            "HostConfig": {"PortBindings": {"8110/tcp": [{"HostIp": "127.0.0.1", "HostPort": "8110"}]}}}


def resolved_config(image, hq_override=False, env=None):
    app = {"image": image, "container_name": auto.APP, "user": "100:101", "read_only": True, "cap_drop": ["ALL"],
           "security_opt": ["no-new-privileges:true"],
           "ports": [{"target": 8110, "protocol": "tcp", "host_ip": "127.0.0.1", "published": "8110"}],
           "volumes": [{"type": "bind", "read_only": True, "source": "/opt/karrygo/admin-backoffice-service/secrets/trust.json",
                        "target": "/run/admin-secrets/trust.json"}],
           "networks": {"admin-private": {}},
           "environment": {"ADMIN_TLS_ADDR": ":8110", "ADMIN_REMOTE_ENABLED": "false"}}
    config = {"services": {"app": app, "migrate": {"image": image}},
              "networks": {"admin-private": {"name": "karrygo-admin-backoffice-service_admin-private"}}, "volumes": {}}
    if hq_override:
        app["volumes"].append({"type": "volume", "read_only": True, "source": "karrygo-admin-hq-bridge", "target": "/run/admin-hq"})
        app["networks"]["karrygo-admin-owner"] = {}
        config["networks"]["karrygo-admin-owner"] = {"name": "karrygo-admin-owner", "external": True}
        config["volumes"]["karrygo-admin-hq-bridge"] = {"name": "karrygo-admin-hq-bridge", "external": True}
        app["environment"].update({"ADMIN_REMOTE_ENABLED": "true", "ADMIN_CUSTOMER_RESOURCE_READ_ENABLED": "true",
                                   "ADMIN_CUSTOMER_ORIGIN": "http://karrygo-customer-service:8101",
                                   "ADMIN_CUSTOMER_RESOURCE_SECRET_FILE": "/run/admin-hq/customer-service/resource.key",
                                   "ADMIN_ACCESS_POLICY_FILE": "/run/admin-hq/policy.json",
                                   "ADMIN_ACCESS_POLICY_KEYS_FILE": "/run/admin-hq/policy-keys.json"})
    app["environment"].update(env or {})
    return config


IMAGE = "ghcr.io/cosmicforgehealthnet/admin-backoffice-service:" + "a" * 40


class AdminAutoDeployTest(unittest.TestCase):
    def test_explicit_staging_identity_does_not_authorize_legacy_pilot_override(self):
        marked = bridge_container(networks=(auto.STAGING_BRIDGE_NETWORK,))
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": "staging"}):
            self.assertFalse(auto.staging_runtime(marked))
            self.assertTrue(auto.staging_runtime(bridge_container()))

    def check(self, old, config, pipeline):
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": pipeline}):
            return auto.check_config(old, config, IMAGE, auto.staging_runtime(old))

    def test_unchanged_config_passes_everywhere(self):
        for app_env, pipeline in (("staging", "staging"), ("production", ""), ("staging", "")):
            self.check(bridge_container(app_env), resolved_config(IMAGE), pipeline)

    def test_only_the_unmarked_bridge_on_the_pinned_staging_runtime_can_add_identity(self):
        old = bridge_container()
        old["Config"]["Env"].remove("APP_ENV=staging")
        old["NetworkSettings"]["Networks"][auto.STAGING_BRIDGE_NETWORK] = {"IPAddress": auto.STAGING_BRIDGE_ADDRESS}
        config = resolved_config(IMAGE, env={"APP_ENV": "staging"})
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": "staging"}), \
                mock.patch.object(auto.socket, "gethostname", return_value="vmi3171522"):
            self.assertTrue(auto.needs_staging_identity(old))
            self.assertFalse(auto.staging_runtime(old))
            _, expected = auto.check_config(old, config, IMAGE, False, mark_staging=True)
            self.assertEqual(expected["runtime"], {"ADMIN_TLS_ADDR": ":8110", "ADMIN_REMOTE_ENABLED": "false", "APP_ENV": "staging"})
            with self.assertRaises(ValueError):
                auto.check_config(old, resolved_config(IMAGE, hq_override=True, env={"APP_ENV": "staging"}),
                                  IMAGE, False, mark_staging=True)
            for value in ("APP_ENV=production", "APP_ENV=", "ADMIN_ENVIRONMENT=production"):
                old["Config"]["Env"].append(value)
                self.assertFalse(auto.needs_staging_identity(old))
                old["Config"]["Env"].pop()
            old["NetworkSettings"]["Networks"][auto.STAGING_BRIDGE_NETWORK]["IPAddress"] = "10.231.12.2"
            self.assertFalse(auto.needs_staging_identity(old))
        old["NetworkSettings"]["Networks"][auto.STAGING_BRIDGE_NETWORK]["IPAddress"] = auto.STAGING_BRIDGE_ADDRESS
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": "production"}), \
                mock.patch.object(auto.socket, "gethostname", return_value="vmi3171522"):
            self.assertFalse(auto.needs_staging_identity(old))
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": "staging"}), \
                mock.patch.object(auto.socket, "gethostname", return_value="another-host"):
            self.assertFalse(auto.needs_staging_identity(old))

    def test_staging_override_is_accepted_on_staging(self):
        extras, expected = self.check(bridge_container(), resolved_config(IMAGE, hq_override=True), "staging")
        self.assertIn(auto.HQ_VOLUME, expected["mounts"])
        self.assertIn(auto.HQ_NETWORK, expected["networks"])
        self.assertEqual(expected["runtime"]["ADMIN_REMOTE_ENABLED"], "true")
        self.assertEqual(expected["runtime"]["APP_ENV"], "staging")
        # Steady state: the bridge already runs with the override.
        running = bridge_container(extra_mounts=[{"Type": "volume", "RW": False, "Name": "karrygo-admin-hq-bridge",
                                                  "Source": "/var/lib/docker/volumes/x/_data", "Destination": "/run/admin-hq"}],
                                   networks=("karrygo-admin-backoffice-service_admin-private", "karrygo-admin-owner"),
                                   env={k: v for k, v in resolved_config(IMAGE, True)["services"]["app"]["environment"].items()})
        self.check(running, resolved_config(IMAGE, hq_override=True), "staging")

    def test_production_refuses_the_same_override(self):
        for app_env, pipeline in (("production", "staging"), ("staging", ""), ("production", "")):
            with self.subTest(app_env=app_env, pipeline=pipeline), self.assertRaises(ValueError):
                self.check(bridge_container(app_env), resolved_config(IMAGE, hq_override=True), pipeline)

    def test_production_refuses_any_admin_env_change(self):
        with self.assertRaises(ValueError):
            self.check(bridge_container("production"), resolved_config(IMAGE, env={"ADMIN_REMOTE_ENABLED": "true"}), "")

    def test_staging_still_refuses_unrelated_changes(self):
        cases = {
            "analytics": {"ADMIN_ANALYTICS_READ_ENABLED": "true"},
            "tls": {"ADMIN_TLS_ADDR": ":9000"},
            "trust": {"ADMIN_TRUST_FILE": "/run/admin-hq/trust.json"},
            "secret outside mount": {"ADMIN_CUSTOMER_RESOURCE_SECRET_FILE": "/run/admin-secrets/server.key"},
            "traversal": {"ADMIN_CUSTOMER_RESOURCE_SECRET_FILE": "/run/admin-hq/../admin-secrets/server.key"},
            "public origin": {"ADMIN_CUSTOMER_ORIGIN": "https://evil.example.com"},
            "flag value": {"ADMIN_REMOTE_ENABLED": "yes"},
            "database": {"ADMIN_BACKOFFICE_DATABASE_URL": "postgres://x"},
        }
        for name, env in cases.items():
            with self.subTest(name), self.assertRaises(ValueError):
                self.check(bridge_container(), resolved_config(IMAGE, hq_override=True, env=env), "staging")

    def test_staging_refuses_other_mounts_and_networks(self):
        config = resolved_config(IMAGE, hq_override=True)
        config["services"]["app"]["networks"]["karrygo-net"] = {}
        config["networks"]["karrygo-net"] = {"name": "karrygo-net"}
        with self.assertRaises(ValueError):
            self.check(bridge_container(), config, "staging")
        config = resolved_config(IMAGE, hq_override=True)
        config["services"]["app"]["volumes"].append({"type": "volume", "read_only": True, "source": "other", "target": "/run/other"})
        with self.assertRaises(ValueError):
            self.check(bridge_container(), config, "staging")
        config = resolved_config(IMAGE, hq_override=True)
        config["services"]["app"]["volumes"][-1]["read_only"] = False
        with self.assertRaises(ValueError):
            self.check(bridge_container(), config, "staging")
        # A volume mount on a production bridge is never accepted.
        running = bridge_container("production", extra_mounts=[{"Type": "volume", "RW": False, "Name": "karrygo-admin-hq-bridge",
                                                                "Source": "/x", "Destination": "/run/admin-hq"}])
        with self.assertRaises(ValueError):
            auto.private_mounts(running, auto.staging_runtime(running))

    def test_mount_arguments_cover_volumes(self):
        args = auto.mount_args({auto.HQ_VOLUME, ("bind", "/opt/karrygo/admin-backoffice-service/secrets/trust.json", "/run/admin-secrets/trust.json")})
        self.assertIn("type=volume,src=karrygo-admin-hq-bridge,dst=/run/admin-hq,readonly", args)
        self.assertTrue(all(a == "--mount" or a.endswith(",readonly") for a in args))


class AdminHQStagingTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = Path(self.dir.name)
        patches = [mock.patch.object(hq, "ROOT", self.root), mock.patch.object(hq, "STATE", self.root / "admin-hq-staging")]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)

    def tearDown(self):
        self.dir.cleanup()

    def test_protected_pilot_blocks_legacy_policy_writes_from_both_settings_hooks(self):
        result = mock.Mock(returncode=0, stdout=json.dumps({hq.SIGNED_PILOT_NETWORK: {}}))
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": "staging"}), \
                mock.patch.object(hq, "docker", return_value=result), \
                mock.patch.object(hq, "inputs") as inputs, \
                mock.patch.object(hq, "container_env", return_value={"APP_ENV": "staging"}), \
                mock.patch.object(hq, "owner_env", return_value={"APP_ENV": "staging"}):
            for args in (["script", "bridge"], ["script", "owner", "customer-service"]):
                with self.subTest(args=args), self.assertRaisesRegex(hq.Refused, "signed read pilot"):
                    hq.main(args)
            inputs.assert_not_called()

    def test_scope_is_required_and_validated(self):
        with self.assertRaises(hq.Refused) as caught:
            hq.scopes({})
        self.assertIn("STAGING_HQ_ADMIN_MARKET", str(caught.exception))
        self.assertIn("KARRYAM_ADMIN_TENANTS", str(caught.exception))
        values = {"HQ_ADMIN_MARKET": "NG-LAG", "HQ_ADMIN_ORGANIZATION": "karryam", "HQ_ADMIN_ZONES": "z1,z2", "HQ_ADMIN_TENANTS": "t1"}
        self.assertEqual(hq.scopes(values), ["NG-LAG:z1:karryam:t1", "NG-LAG:z2:karryam:t1"])
        for bad in ("*", "a:b", "", "white space"):
            with self.subTest(bad=bad), self.assertRaises(hq.Refused):
                hq.scopes({**values, "HQ_ADMIN_ZONES": bad})

    def test_secrets_are_generated_once_and_never_replaced(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            base = hq.ensure_secrets()
        first = {p: p.read_text() for p in base.rglob("*.key")}
        self.assertEqual(len(first), len(hq.OWNERS) * len(hq.CHANNELS))
        for path, text in first.items():
            self.assertGreaterEqual(len(base64.urlsafe_b64decode(text.strip() + "==")), 32)
            self.assertNotIn(text.strip(), out.getvalue())
        self.assertEqual(len(set(first.values())), len(first))
        with contextlib.redirect_stdout(io.StringIO()):
            hq.ensure_secrets()
        self.assertEqual({p: p.read_text() for p in base.rglob("*.key")}, first)
        broken = next(iter(first))
        broken.write_text("short\n")
        with self.assertRaises(hq.Refused), contextlib.redirect_stdout(io.StringIO()):
            hq.ensure_secrets()
        self.assertEqual(broken.read_text(), "short\n")

    def test_pending_policy_reload_survives_failure_and_retries_with_same_policy(self):
        hq.STATE.mkdir()
        (hq.STATE / "policy.json").write_text("a signed policy")
        (hq.STATE / "policy-keys.json").write_text("trusted keys")
        pending = hq.STATE / "policy-reload.pending"
        pending.touch()
        rows = hq.register()
        with mock.patch.object(hq, "require_staging_caller"), mock.patch.object(hq, "inputs", return_value=({}, [])), \
                mock.patch.object(hq, "scopes", return_value=[]), mock.patch.object(hq, "ensure_network"), \
                mock.patch.object(hq, "ensure_secrets", return_value=hq.STATE), mock.patch.object(hq, "ensure_policy", return_value=False), \
                mock.patch.object(hq, "sync_volume"), mock.patch.object(hq, "CHANNELS", ()), \
                mock.patch.object(hq, "restart_if_running", side_effect=[hq.Refused("reload failed"), None]) as restart:
            with self.assertRaises(hq.Refused):
                hq.prepare()
            self.assertTrue(pending.exists())
            hq.prepare()
            self.assertFalse(pending.exists())
            hq.prepare()
            self.assertEqual(restart.call_count, 2)
            restart.assert_called_with([hq.BRIDGE_CONTAINER] + [rows[o]["container"] for o in hq.OWNERS])

    def test_policy_reload_refuses_non_staging_container(self):
        state = [{"State": {"Running": True}, "Config": {"Env": ["APP_ENV=production"]},
                  "Mounts": [{"Name": hq.BRIDGE_VOLUME, "Destination": hq.MOUNT}]}]
        response = mock.Mock(returncode=0, stdout=json.dumps(state))
        with mock.patch.object(hq, "docker", return_value=response) as docker:
            with self.assertRaisesRegex(hq.Refused, "non-staging"):
                hq.restart_if_running([hq.BRIDGE_CONTAINER])
            docker.assert_called_once_with("inspect", hq.BRIDGE_CONTAINER)

    def test_owner_override_switches_only_admin_channels(self):
        values = {"APP_ENV": "staging"}
        data = hq.owner_override("customer-service", "CUSTOMER", values)
        env = data["services"]["app"]["environment"]
        self.assertEqual(env["CUSTOMER_ADMIN_RESOURCE_READ_ENABLED"], "true")
        self.assertNotIn("CUSTOMER_ADMIN_COMMAND_WRITES_ENABLED", env)   # no owner context keys yet
        self.assertTrue(all(k.startswith("CUSTOMER_ADMIN_") for k in env))
        self.assertTrue(all(v == "true" or v.startswith(hq.MOUNT + "/") for v in env.values()))
        self.assertEqual(data["services"]["app"]["volumes"][0]["read_only"], True)
        self.assertIn(hq.NETWORK, data["services"]["app"]["networks"])
        with_keys = hq.owner_override("customer-service", "CUSTOMER", {"APP_ENV": "staging", "CUSTOMER_ADMIN_CONTEXT_KEYS_FILE": "/run/x"})
        self.assertEqual(with_keys["services"]["app"]["environment"]["CUSTOMER_ADMIN_COMMAND_READBACK_ENABLED"], "true")
        # The gate accepts it on staging only.
        home = self.root / "customer-service"
        home.mkdir()
        (home / "customer.env").write_text("APP_ENV=staging\n")
        (home / gate.OVERRIDE_NAME).write_text(json.dumps(data))
        gate.check(home / "customer.env", "staging")
        with self.assertRaises(ValueError):
            gate.check(home / "customer.env", "")

    def test_bridge_override_passes_the_staging_deploy_rules(self):
        rows = hq.register()
        for service in hq.OWNERS:
            row = rows[service]
            home = self.root / row["home"]
            home.mkdir(parents=True, exist_ok=True)
            (home / row["env"]).write_text("APP_ENV=staging\n")
        data = hq.bridge_override(rows)
        env = data["services"]["app"]["environment"]
        for key, value in env.items():
            self.assertTrue(auto.staging_env_change(key, value), key)
            self.assertNotIn("ANALYTICS", key)
        for prefix in hq.OWNERS.values():
            self.assertIn("ADMIN_" + prefix + "_ORIGIN", env)
        self.assertEqual(data["services"]["app"]["volumes"][0]["source"], auto.HQ_VOLUME[1])
        self.assertEqual(data["services"]["app"]["volumes"][0]["target"], auto.HQ_VOLUME[2])
        self.assertEqual(data["services"]["app"]["networks"], {auto.HQ_NETWORK: {}})

    def test_owner_table_matches_the_register_and_owner_profiles(self):
        rows = hq.register()
        source = "".join(p.read_text() for p in (ROOT / "shared" / "go" / "adminowner").glob("*.go") if not p.name.endswith("_test.go"))
        for service, prefix in hq.OWNERS.items():
            self.assertIn(service, rows)
            self.assertRegex(source, r'Owner:\s*"' + re.escape(service) + r'".*Prefix:\s*"' + re.escape(prefix) + '"')

    def test_staging_caller_is_required(self):
        with mock.patch.dict(os.environ, {"KARRYGO_DEPLOY_ENVIRONMENT": ""}), self.assertRaises(hq.Refused):
            hq.require_staging_caller()

    def test_purposes_fit_the_policy_bounds(self):
        _, purposes = hq.inputs()
        self.assertTrue(0 < len(purposes) <= 128)
        self.assertEqual(len(purposes), len(set(purposes)))
        for p in ("admin_ui_capabilities", "operation_readback", "hq_event_sync", "verification_inbox", "verification-review"):
            self.assertIn(p, purposes)
        self.assertTrue(all(hq.OPAQUE.match(p) for p in purposes))

    def test_every_owner_has_a_settings_hook_that_calls_it(self):
        for service in hq.OWNERS:
            hook = (ROOT / "deploy" / "platform" / "settings" / (service + ".sh")).read_text()
            self.assertIn("admin-hq-staging.py owner " + service, hook)
            self.assertIn("KARRYGO_DEPLOY_ENVIRONMENT=staging", hook)
        hook = (ROOT / "deploy" / "platform" / "settings" / "admin-backoffice-service.sh").read_text()
        self.assertIn("admin-hq-staging.py bridge", hook)

    def test_workflow_ships_the_static_policy_builder_and_scope_inputs(self):
        workflow = (ROOT / ".github" / "workflows" / "deploy-staging-auto.yml").read_text()
        self.assertIn("CGO_ENABLED=0", workflow)
        self.assertIn("bin/hq-staging-policy", workflow)
        for name in ("MARKET", "ORGANIZATION", "ZONES", "TENANTS"):
            self.assertIn("vars.STAGING_HQ_ADMIN_" + name, workflow)
        self.assertIn("settings/hq-staging.inputs", workflow)


if __name__ == "__main__":
    unittest.main()
