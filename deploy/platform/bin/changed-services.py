"""Decide which services a set of changed files actually affects.

    changed-services.py <candidate keys...>  < changed-file-list

Prints the affected keys, space separated, in the order given.

A service's image is built from exactly two inputs (services/Dockerfile and
the per-service Dockerfiles copy nothing else): its own folder
services/<key>/ and the shared module shared/go/. So:

- services/<key>/...            -> that service.
- services/driver-service/...   -> the three driver modes keep their service
                                   keys but live in this one module (see
                                   build-args.sh). A mode is picked by its own
                                   folder (<mode>/: code, migrations, seeds),
                                   the module's go.mod/go.sum, and any other
                                   package of the module its command imports
                                   (internal/driverlink, internal/modhost, ...),
                                   measured with `go list -deps`. The combined
                                   key driver-service is picked by any change
                                   in the folder.
- The Backoffice hq-staging-policy host tool is built separately and is never
  installed in the running Backoffice app image.
- go.work, go.work.sum          -> nothing. Neither file is copied into any
                                   image; each service builds from its own
                                   go.mod/go.sum. (A checksum-only go.work.sum
                                   change used to redeploy every service.)
- services/Dockerfile           -> every service built with the shared
                                   Dockerfile (deploy/platform/services.tsv).
- shared/go/go.mod or go.sum    -> every service that requires the shared
                                   module (its dependency versions changed).
- shared/go/<pkg>/... (Go code) -> only services whose build imports that
                                   package, directly or transitively, measured
                                   with `go list -deps` on the service module.
- shared/go/<non-Go file>       -> services importing the package that owns
                                   the folder (embedded files live there).

If the import graph cannot be computed (go missing, a module that does not
load), the script fails rather than guessing: deploying too little is worse
than a red run that someone reads.
"""
import atexit
import os
import shutil
import subprocess
import tempfile
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
SHARED_MODULE = "cosmicforge/logistics/shared/go"


def shared_dockerfile_services():
    keys = set()
    for line in (ROOT / "deploy/platform/services.tsv").read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        cols = [c.strip() for c in line.split("|")]
        if len(cols) > 1 and cols[1] == "shared":
            keys.add(cols[0])
    return keys


# Driver modes built from services/driver-service (build-args.sh).
DRIVER_MODULE = "driver-service"
DRIVER_MODE_FOLDERS = {
    "driver-taxi-service": "taxi",
    "driver-dispatch-delivery-service": "dispatch",
    "driver-hauling-service": "hauling",
}


def module_of(key):
    """The services/ folder holding the key's go.mod, and what its image builds."""
    mode = DRIVER_MODE_FOLDERS.get(key)
    if mode and not (ROOT / "services" / key).exists():
        return DRIVER_MODULE, f"./{mode}/cmd"
    return key, "./..."


def requires_shared(key):
    mod = ROOT / "services" / module_of(key)[0] / "go.mod"
    return mod.exists() and SHARED_MODULE in mod.read_text()


_BUILD_ROOT = None


def _build_root():
    """A scratch copy of the image build context (shared/go + services/<key>).

    The image build copies exactly these two trees and lets `go mod download`
    complete go.sum inside the container. Doing the same here in a scratch
    directory keeps the repository checkout untouched.
    """
    global _BUILD_ROOT
    if _BUILD_ROOT is None:
        _BUILD_ROOT = Path(tempfile.mkdtemp(prefix="changed-services-"))
        atexit.register(shutil.rmtree, _BUILD_ROOT, True)
        shutil.copytree(ROOT / "shared/go", _BUILD_ROOT / "shared/go", ignore=shutil.ignore_patterns(".git"))
    return _BUILD_ROOT


_DEPS = {}


def build_deps(key):
    """Every package (import path) in the service's build graph (non-test packages)."""
    folder, packages = module_of(key)
    if (folder, packages) in _DEPS:
        return _DEPS[(folder, packages)]
    source = ROOT / "services" / folder
    if not (source / "go.mod").exists():
        return set()
    service_dir = _build_root() / "services" / folder
    if not service_dir.exists():
        shutil.copytree(source, service_dir, ignore=shutil.ignore_patterns(".git", "node_modules", ".next"))
    env = dict(os.environ, GOWORK="off", GOFLAGS="-mod=mod")
    result = subprocess.run(
        ["go", "list", "-deps", "-f", "{{.ImportPath}}", packages],
        cwd=service_dir, env=env, capture_output=True, text=True,
    )
    if result.returncode != 0:
        sys.stderr.write(result.stderr)
        raise SystemExit(f"cannot compute the import graph of {key}")
    _DEPS[(folder, packages)] = set(result.stdout.split())
    return _DEPS[(folder, packages)]


def imported_shared_packages(key):
    """Every shared/go package in the service's build graph (non-test packages)."""
    return {p for p in build_deps(key) if p == SHARED_MODULE or p.startswith(SHARED_MODULE + "/")}


def driver_mode_affected(key, path):
    """Whether a changed services/driver-service/... file is in a mode's image."""
    mode = DRIVER_MODE_FOLDERS[key]
    rest = path[len(f"services/{DRIVER_MODULE}/"):]
    if rest.startswith(mode + "/") or rest in ("go.mod", "go.sum"):
        return True
    # Each mode imports only its own folder and the module's internal/ (the
    # combined cmd/, the driver account and platform/ are never in a
    # single-mode image), so only internal/ needs the import graph.
    if not rest.endswith(".go") or not rest.startswith("internal/"):
        return False
    module_path = "cosmicforge/logistics/services/" + DRIVER_MODULE
    package = module_path + ("/" + os.path.dirname(rest) if os.path.dirname(rest) else "")
    return package in build_deps(key)


def main():
    candidates = sys.argv[1:]
    changed = [line.strip() for line in sys.stdin if line.strip()]
    shared_dockerfile = shared_dockerfile_services()

    picked = set()
    shared_packages = set()
    shared_module_files = False
    for path in changed:
        if path in ("go.work", "go.work.sum"):
            continue
        if path.startswith("services/admin-backoffice-service/cmd/hq-staging-policy/"):
            continue
        if path in ("services/Dockerfile", "deploy/platform/bin/migrate.sh"):
            picked |= {k for k in candidates if k in shared_dockerfile}
            continue
        if path in ("shared/go/go.mod", "shared/go/go.sum"):
            shared_module_files = True
            continue
        if path.startswith("shared/go/"):
            folder = os.path.dirname(path[len("shared/go/"):])
            shared_packages.add(SHARED_MODULE + ("/" + folder if folder else ""))
            continue
        for k in candidates:
            if path.startswith(f"services/{k}/"):
                picked.add(k)
            elif (module_of(k)[0] == DRIVER_MODULE and k != DRIVER_MODULE
                  and path.startswith(f"services/{DRIVER_MODULE}/") and driver_mode_affected(k, path)):
                picked.add(k)

    if shared_module_files:
        picked |= {k for k in candidates if requires_shared(k)}
    if shared_packages:
        for k in candidates:
            if k in picked or not requires_shared(k):
                continue
            if imported_shared_packages(k) & shared_packages:
                picked.add(k)

    print(" ".join(k for k in candidates if k in picked))


if __name__ == "__main__":
    main()
