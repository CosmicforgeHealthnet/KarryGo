# Karryam staging policy and workload renewal

The lifecycle timer renews the accepted staging read pilot and extends certificate enrollments inside a time-limited authorization. It can pre-enroll a replacement certificate only when both authorizers list that exact fingerprint with `allow_new`. Certificate issuance and switching the credential mounted by HQ use the approved PKI and staged Karryam credential procedure. HMAC, staff signing, server certificate and client-chain expiries raise alerts. The timer never extends the lifetime of those keys.

## Activation prerequisites

- Recover the expired pilot and enrollment through the separately approved recovery path. Confirm mTLS, HMAC and Ed25519 signed reads from both Karryam Admin workloads and an owner resource read. Confirm CF Meet retirement and both signed CF Meet probes before any Karryam container replacement.
- Use the protected policy mounts on the same host. The promoter requires the Backoffice and every owner named by the signed policy. It resolves configured policy files through the innermost read-only bind or volume mount and checks each host path against the protected staging roots. Keep the existing whole-catalog staging generation path disabled for these mounts.
- Give the timer a dedicated Bridge database login. Grant SELECT on policy revisions and principal metadata, and UPDATE of `expires_at` on principals. Grant the listed enrollment INSERT columns only when an independently approved replacement enrollment is part of the rollout. Grant INSERT on the existing append-only Bridge audit table, including the identity sequence usage if required by the database. Grant no DELETE, revocation, schema or domain rights. Keep its connection info in a mode-0600 file using the authorized host-private DB transport. Never publish the database port.
- Use separate keys for the policy signer, owner and independent approver. Save the two approval public keys as unpadded base64url raw Ed25519 keys in protected files. Preserve the approvals, promoted-policy journal and service journal in the existing protected evidence store.
- Use the existing host monitoring pipeline to deliver `daemon.alert` entries tagged `karryam-admin-lifecycle`. Confirm that this alert reaches the on-call channel during commissioning. The timer emits alerts 14 days ahead and also fails visibly on refused or interrupted renewals.

## Approval envelope

Compute the stable scope digest from the valid mounted policy and its accepted DB checksum.

```bash
KARRYGO_DEPLOY_ENVIRONMENT=staging hq-staging-policy lifecycle-scope \
  -policy-file "$CURRENT_POLICY" -trusted-keys-file "$POLICY_KEYS" \
  -accepted-checksum "$ACCEPTED_POLICY_CHECKSUM"
```

The independent approvers sign the domain prefix `karryam-staging-lifecycle-authorization-v1` followed by one newline and the exact embedded JSON document bytes. The envelope has `document`, `owner_signature` and `reviewer_signature`; signatures use unpadded base64url. Preserve exact document bytes when placing them in the envelope. The signed document fields are:

| Field | Authorized value |
|---|---|
| `environment`, `product`, `policy_id` | `staging`, `karryam`, `karryam-staging-operations-readonly` |
| `approval`, `scope_sha256` | Approval reference in the mounted policy and the stable digest printed above |
| `policy_promoter_sha256` | SHA-256 of the reviewed installed promoter |
| `starts_at`, `expires_at` | Approved RFC3339 interval of at most 366 days |
| `policy_days`, `enrollment_days` | Maximum interval for one renewal, 1–90 days |
| `bridge_feed_only` | Defaults to `false`. Both approvers can explicitly allow Bridge-only renewal while all policy-named owners still lack a policy mount. The mounted policy and its complete signed rule set are preserved. |
| `workloads` | Entries with `sha256`, `uri`, `audience` and `allow_new`. Fingerprint is SHA-256 of the public certificate DER. |

Use `allow_new:false` for current certificates. To overlap an approved replacement, add its verified public certificate and exact grant binding with `allow_new:true`. A revoked or expired existing enrollment requires recovery under fresh authorization. Shorter certificate, issuer, policy and grant deadlines bound the database expiry.

For a signed `bridge_feed_only:true` grant, configure only the Backoffice policy mount. Install the packaged `recover-karryam-read-pilot.py` at `/usr/local/lib/karryam-admin-lifecycle/recover-karryam-read-pilot.py` with executable permissions and use that path and its package digest for the signed probe. With a single revision argument it verifies the accepted Bridge revision and signed feed requests from both workloads. The promoter refuses this mode as soon as a policy-named owner has a configured policy or its staging identity cannot be verified. Commission the complete consumer set and switch to a new independently signed grant when owner enrollment begins.

## Host configuration

Provision root-owned, non-group-writable files in `/etc/karryam-admin-lifecycle`. `renewal.json` contains absolute paths under these keys:

```text
authorization, owner_public_key, reviewer_public_key, policy, policy_keys,
policy_signer, bridge_trust, client_ca, server_certificate, database_url_file,
workload_certificates (array), policy_promoter, pending_directory
```

Use `/var/lib/karryam-admin-lifecycle` as the pending directory. In `promotion.json`, set `targets` to an array of exact `container`, `source` and `destination` entries. Set `signed_probe` and `signed_probe_sha256` to the root-owned, reviewed probe executable and its digest. Pass the probe the expected policy revision as its sole argument. It must exit successfully only after checking the accepted Bridge revision, signed app and worker connectivity, and a genuine scoped read from each approved owner. This is separate from unauthenticated health. Include the exact target mount **parent directories** in a systemd drop-in `ReadWritePaths` so atomic replacements work under `ProtectSystem=strict`.

Deployment safety acceptance builds the official `karryam-admin-lifecycle-<commit>` artifact, including the installer, documentation, unit files and runtime manifest. The staging workflow checks mandatory CI on the exact commit, downloads that artifact, validates the checksums and transfers it using the existing deploy identity and pinned SSH host key. It publishes the verified commit in `/opt/karrygo/releases/karryam-lifecycle-current`. This is a deploy-owned inbox.

On `vmi3171522`, root runs the bootstrap once from the reviewed immutable commit, after verifying the bootstrap SHA-256 out of band. Pass the approved `runtime.sha256` **file digest** from the successful exact-commit CI log:

```bash
sudo /usr/bin/python3 -I bootstrap-admin-lifecycle.py bootstrap --approve-sha256 "$APPROVED_RUNTIME_MANIFEST_SHA256"
```

The root bootstrap installs a fixed consumer and enables its persistent package timer. It snapshots and validates only the six named runtime files against the approved digest before installation. It never executes a script from the deploy-owned inbox. Subsequent inbox deliveries with the same approved runtime are reconciled automatically. A byte change to the privileged runtime can deploy automatically after the genuine owner and independent reviewer sign its exact manifest digest. CI and the deploy identity have no permission to forge that approval, install systemd units or execute a command as root. The updater verifies the installed manifest before a renewal can start, including after interrupted updates.

For a privileged runtime update, use the SHA-256 of `runtime.sha256` reported by CI. The release approval document has `repository: CosmicforgeHealthnet/KarryGo`, `environment: staging`, `product: karryam`, `runtime_sha256`, a strictly increasing positive integer `generation`, and RFC3339 `starts_at` and `expires_at` at most 366 days apart. Each approver signs the prefix `karryam-staging-lifecycle-runtime-v1` plus a newline and the exact document bytes, using the existing trusted approval public-key pair. Store only the signed envelope in `deploy/platform/systemd/karryam-admin-lifecycle-runtime-authorization.json`. Its three fields are `document` (the exact document bytes in unpadded base64url), `owner_signature` and `reviewer_signature` (both unpadded base64url). Delivery includes the envelope automatically. Older generations are refused. Promoter changes still require a matching approved promoter digest in the live renewal grant before activation.

If `renewal.json` is absent, the bootstrap inventories the signed policy and enrolled workload identities into root-only `/etc/karryam-admin-lifecycle/approval-inputs.json`. To commission with the current exact bindings, place these approved files under `/etc/karryam-admin-lifecycle` with root ownership and mode 0600:

- `authorization.json` contains both genuine signatures, the scope and the deadline.
- `owner.pub` and `reviewer.pub` contain the independently trusted approval public keys.
- `policy-signer.key` contains the already trusted signer.
- `bridge-db.dsn` contains the dedicated restricted login using host-private DB transport.

The bootstrap creates `renewal.json` and the read-only mount map for a signed Bridge-only grant. It requires the reviewed owner mount map and signed owner probe for a full owner grant. If files are missing, the installed renewal timer stays inactive and the package process reports each missing path. It repeats commissioning as protected files become available. To verify immediately after the files are provisioned:

```bash
sudo /usr/local/sbin/karryam-admin-lifecycle-host check
sudo systemctl list-timers karryam-admin-lifecycle.timer karryam-admin-lifecycle-package.timer
sudo systemctl start karryam-admin-lifecycle-alert.service
sudo journalctl -u karryam-admin-lifecycle.service -u karryam-admin-lifecycle-alert.service --since today --no-pager
```

Commissioning checks the approval envelope, signing key, restricted database login, enrolled workload bindings and all policy consumers before starting the renewal timer. It reports `karryam_lifecycle_preflight_ok`, the verified grant expiry and `KARRYAM_LIFECYCLE_TIMER_ACTIVE`. The timer is enabled at boot and catches up after downtime. The initial normal run can promote only if the existing authorization, expiry, mount checks and signatures permit it. Confirm the test alert reached the existing Karryam on-call route.

If a rollout is interrupted, the timer resumes the archived candidate using the same two-signature authorization. The owner reloads precede Backoffice. A changed authorization or mount map holds the journal for review. Keep the journal and forward-recover the accepted revision. Release acceptance requires a signed probe at the promoted revision, the enrollment expiry moving within bounds, and an independently observed alert delivery.
