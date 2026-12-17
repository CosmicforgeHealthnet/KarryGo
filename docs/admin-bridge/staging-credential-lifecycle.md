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

Download the `karryam-admin-lifecycle-<commit>` artifact from the successful Deployment safety acceptance push run on staging. Confirm `BUILD_SHA` equals the reviewed staging commit and verify every file with `sha256sum --check SHA256SUMS`. Install the binary and promoter under `/usr/local/lib/karryam-admin-lifecycle`, and install the three matching units. Run `systemd-analyze verify` on the installed units. With the protected probe and alert route ready, run:

```bash
sudo systemctl daemon-reload
sudo env KARRYGO_DEPLOY_ENVIRONMENT=staging /usr/local/lib/karryam-admin-lifecycle/hq-staging-policy lifecycle -check-only -config /etc/karryam-admin-lifecycle/renewal.json
sudo systemctl start karryam-admin-lifecycle.service
sudo journalctl -u karryam-admin-lifecycle.service --since today --no-pager
sudo systemctl enable --now karryam-admin-lifecycle.timer
sudo systemctl list-timers karryam-admin-lifecycle.timer
```

Commissioning checks the approval envelope, signing key, enrolled workload bindings, and every policy consumer before starting the timer. The `karryam_lifecycle_preflight_ok` marker confirms that the checks passed without replacing any policy, updating enrollment, or restarting a container.

If a rollout is interrupted, the timer resumes the archived candidate using the same two-signature authorization. The owner reloads precede Backoffice. A changed authorization or mount map holds the journal for review. Keep the journal and forward-recover the accepted revision. Release acceptance requires a signed probe at the promoted revision, the enrollment expiry moving within bounds, and an independently observed alert delivery.
