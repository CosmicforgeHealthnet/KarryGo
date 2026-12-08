"""Verify an exact KarryGo release against the contract approved in HQ staging."""

import hashlib
import json
import re
import sys
from pathlib import Path


OPENAPI = "services/admin-backoffice-service/docs/openapi/"
EXPECTED = {
    "karrygo-backoffice-v1.json": (
        "artifacts",
        {OPENAPI + name for name in (
            "KARRYGO_ADMIN_CAPABILITY_MATRIX.json", "openapi.json", "SHA256SUMS", "signing-profile.md"
        )},
    ),
    "karrygo-owner-commands.v1.json": ("source_files", {
        f"shared/go/admincommand/{name}.go" for name in (
            "notification", "partner", "referral", "specs", "support", "vendor", "verification", "wallet"
        )
    }),
    "karrygo-event-adapters.v1.json": ("source_files", {
        "shared/go/adminevents/adapters.go", "shared/go/adminevents/registry.go"
    }),
}


def differences(candidate, pin_dir):
    mismatches = []
    for metadata, (field, required) in EXPECTED.items():
        document = json.loads((pin_dir / metadata).read_text(encoding="utf-8"))
        declared = document[field]
        if set(declared) != required:
            raise ValueError(f"{metadata}: unexpected file set")
        for path, digest in sorted(declared.items()):
            if not isinstance(digest, str) or re.fullmatch(r"[a-f0-9]{64}", digest) is None:
                raise ValueError(f"{metadata}: invalid digest")
            raw = (candidate / path).read_bytes()
            if field == "source_files":
                raw = raw.replace(b"\r\n", b"\n")
            if hashlib.sha256(raw).hexdigest() != digest:
                mismatches.append(path)
    return mismatches


if __name__ == "__main__":
    try:
        candidate, pin_dir = map(Path, sys.argv[1:])
        mismatches = differences(candidate, pin_dir)
    except (OSError, ValueError, TypeError, KeyError) as error:
        print(f"BACKOFFICE_CONTRACT_UNVERIFIED {type(error).__name__}", file=sys.stderr)
        sys.exit(1)
    if mismatches:
        print("BACKOFFICE_CONTRACT_DRIFT " + ", ".join(mismatches), file=sys.stderr)
        sys.exit(1)
    print("BACKOFFICE_CONTRACT_MATCH")
