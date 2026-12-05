# HQ approvals and authorization in the admin bridge (KG1)

Written 2026-12-05 for stream KG1 of `hq-control-build-plan-2026-12-05.md` (contract C5, receiving C4). Updated the same day for the owner decision below.

## The rule

Centralized Admin (HQ) decides who may act. The bridge (`services/admin-backoffice-service`) executes. Owner services still run their own process: state machine, validation, version fences, idempotency, ledger, refund pipeline, Paystack, audit.

**No second approval (owner decision 2026-12-05).** No KarryAm admin action requires a second approval. The HQ staff member who holds the right Centralized Admin permission runs the action directly. An HQ approval can still be carried (the contract support below is unchanged) and is then checked, recorded and consumed once, but it is never required. Bridge-local approvals stay retired (`410`).

## What the bridge checks now

Every request still passes, in order:

1. Private transport, mTLS workload identity, HMAC v2 (`X-HQ-Key-ID`).
2. The Ed25519 staff assertion, including `request_digest`, which binds the method, URI and exact body.
3. Replay (nonce and `jti`) and the revocation list (see "Revocation" below).
4. **Authorization**:
   - the assertion's `permissions` include the capability's permission; and
   - the signed access policy enables that capability: it binds the capability to its owner and source contract, and lists the accepted purposes and exact scopes (market, zone, organization, tenant).

   Roles do not decide. The bridge accepts the role HQ sends (`hq_staff`). Policy rules may list roles for readers (`["hq_staff"]`), but `adminpolicy.AuthorizeDelegation` ignores them. Scope, purpose, owner, contract and the R3/R4 strong-assurance (`acr`) checks are unchanged.

## HQ approvals on the staff assertion (optional)

The assertion may carry an optional `hq_approval` claim (schemas `StaffAssertion.json` and `StaffAssertionZones.json`):

```json
{ "approval_id": "<uuid>", "requester_ref": "<staff id>", "approver_ref": "<staff id>",
  "approved_at": "<RFC3339>", "expires_at": "<RFC3339>", "command_digest": "sha256:<hex>" }
```

The verifier (`internal/security/assertion.go`) refuses the assertion unless:

- `approval_id` is a canonical lowercase UUID;
- `requester_ref` is the assertion subject and `approver_ref` is a different staff member;
- `approved_at` is not in the future beyond a 30 second skew;
- `expires_at` is after both `approved_at` and now, and at most 24 hours after `approved_at`;
- `command_digest` has the form `sha256:<64 hex>`. The bridge records it but does not recompute it: HQ and product-integration-core bind the digest to the command, and `request_digest` already binds the body the bridge executes.

Unknown fields inside `hq_approval` are refused, like everywhere else in the assertion.

### Owner commands (`ownercommandops`)

Every action in every `shared/go/admincommand` spec now has `RequiresApproval: false` (wallet, vendor, referral, support, verification, customer, taxi, dispatch, hauling, fleet, notification, partner). The field and the `Approval` contract stay, so an approval can still be carried. `TestNoOwnerActionRequiresASecondApproval` fails if any action requires one again.

A submission without `approval_id` runs directly: no approval row is written and the owner receives no `Approval`. A submission that names an `approval_id` needs `hq_approval` with the same `approval_id`, requested by the submitting staff member and approved by someone else. In the same transaction that begins the operation, the bridge:

1. inserts the decision into `admin_command_approvals` as `APPROVED` with `source = 'HQ'`, bound to the bridge's own intent digest (staff, purpose, five-dimension scope, exact command);
2. consumes it exactly as before (`CONSUMED`, `consumed_operation_id`), auditing `APPROVED` (actor: the HQ approver) and `CONSUMED`.

An approval id that already exists is never overwritten. Only an unconsumed `source = 'HQ'` row for exactly this intent is consumed, so a reused HQ approval, a different command, another staff member or a row left by the retired bridge-local flow is refused with `409 approval_unusable` before the owner is called. A replay of an existing operation identity reconciles and needs no approval.

Owners receive the unchanged contract: `Approval{ApprovalID, ApproverRef: <HQ approver>, IntentDigest: <bridge intent digest>, ApprovedAt: <HQ approved_at>}`.

### Requested-at window of approved commands

This applies only when a command carries an approval. HQ fixes the command, and its digest, when a staff member creates the action request; the approval may come hours later and the requester executes after that. `admincommand.Command.Validate` therefore bounds `requested_at` by the approval whenever the command carries one:

- `approved_at - 24 h - 5 min <= requested_at <= approved_at + 1 min`, and never in the future;
- the approval itself must be at most 24 hours old (unchanged), which caps the command's lifetime.

A command without an approval keeps the five-minute freshness window. The Bridge (`ownercommandops`) and every owner use the same check, so neither refuses an approved command only because it was drafted before the approval. Karryam Admin applies the same window before it signs.

### Campaigns and exports (`hqops`)

`hq.campaigns.submit` and `hq.exports.create` need no approval: `approval_id` is optional in `HQCampaignSubmission` and `HQExportRequest`, and the campaign intent may carry zero approvals (`admincampaign.Intent.Validate`). When `approval_id` is sent, it must name the `hq_approval` on the assertion; the bridge records it in `admin_hq_approvals` as `APPROVED` with `source = 'HQ'` (bound to its own campaign or export subject and digest) and consumes it in the transaction that records the campaign operation or creates the export. Migration `010_optional_hq_approvals.sql` makes `admin_campaign_operations.approval_id` and `admin_exports.approval_id` nullable (still unique).

### Retired bridge-local approvals

These routes now answer `410 approval_moved_to_hq` (audited, never retryable), whatever is configured:

- `<domain>.command.approval.propose` and `<domain>.command.approval.decide` (every owner domain);
- `hq.approvals.propose` and `hq.approvals.decide`.

`<domain>.command.approval.read` and `hq.approvals.read` stay, so existing approvals remain readable.

### Migration

`migrations/008_hq_approvals.sql` adds `source` (`BRIDGE` default, or `HQ`) and `hq_command_digest` to `admin_command_approvals` and `admin_hq_approvals`, with a check that an `HQ` row always has its digest. Existing rows keep `BRIDGE`. The immutability guards are unchanged because these columns never change after insert. `008_hq_approvals_down.sql` documents the reverse; the runner never executes down files.

## Signed access policies

A policy is no longer a second role system. It keeps:

- the switch: a capability is on only while a signed, approved, current policy contains its rule;
- ownership: each rule names the owner service and source contract the bridge and owner check;
- purposes and exact scopes.

`adminpolicy.MaxRules` (1024) and `adminpolicy.MaxDocumentBytes` (2 MiB) replace the old 128-rule and 256 KiB bounds, so one document can enable every capability.

### Staging policy

`services/admin-backoffice-service/cmd/hq-staging-policy` builds a policy that switches on every capability the bridge authorizes through a policy (225 permissions today). Owners and contracts come from `bridge.PolicyBindings()`, the same table the bridge checks, so the policy cannot drift from the code.

```bash
cd services/admin-backoffice-service
# Unsigned document, for governance to sign:
go run ./cmd/hq-staging-policy -approval-reference <ref> \
  -scopes NG:LAG:<org>:<tenant> -purposes <purpose,...> > /tmp/staging-policy.json
# Or signed, with a key file kept outside the repository:
go run ./cmd/hq-staging-policy -approval-reference <ref> -scopes ... -purposes ... \
  -private-key-file /run/admin-secrets/policy-signing.key -key-id <kid> -out /run/admin-secrets/access-policy.json
```

- `-generate-key-file <path>` creates the signing key there when it is missing (never replacing an existing key) and signs with it; `-public-keys-out <path>` writes the matching trusted-keys file (`{"<key id>": "<base64url public key>"}`) that `ADMIN_ACCESS_POLICY_KEYS_FILE` and the owners' `*_ACCESS_POLICY_KEYS_FILE` read. Before 2026-12-05 the signed output was indented, which also re-indented the embedded document and broke its signature; it is now written compact.
- Point `ADMIN_ACCESS_POLICY_FILE` (and each owner service's policy setting) at the signed file, and `ADMIN_ACCESS_POLICY_KEYS_FILE` at the matching public key.
- Media disclosure is included (`-media-max-grant-seconds`, default 900; source capabilities from the case specs).
- Analytics reports stay blocked until the privacy owner supplies `-analytics-disclosure-file` (cohort, rounding and rate limits are privacy decisions, not defaults this tool invents).
- No private key is committed anywhere. `docs/admin/policies/admin-access-policy-v1.draft.json` stays a DRAFT and still blocks.

### Live on staging through the pipeline (owner decision 2026-12-05)

Staging only; production is checked exactly as before. Nobody logs in to the server: the automatic staging deploy does it.

- **Gates.** `check-admin-disabled.py` accepts enabled Admin flags only when the staging pipeline calls it (`KARRYGO_DEPLOY_ENVIRONMENT=staging`, exported by `auto-deploy-one.sh` and `staging-special.sh`) and the settings file declares exactly `APP_ENV=staging`. Analytics flags are refused everywhere. `admin-auto-deploy.py` accepts, on a staging bridge only, the override `/opt/karrygo/admin-backoffice-service/admin-hq-staging.override.json`. The override can do three things and nothing else:
  - add one read-only volume (`karrygo-admin-hq-bridge` at `/run/admin-hq`);
  - join one internal network (`karrygo-admin-owner`; never `karrygo-net`);
  - change `ADMIN_*` rollout flags, `http://karrygo-*` owner origins and `/run/admin-hq/*` file paths.

  The rehearsal runs the configuration the deploy will apply. Tests: `scripts/release/test_admin_hq_staging.py` and `test_gate.py`.
- **Settings hooks.** `deploy/platform/settings/<owner>.sh` and `admin-backoffice-service.sh` run `bin/admin-hq-staging.py`. The script:
  - generates each bridge-to-owner key once and never replaces it: resource, command write and command readback, under `/opt/karrygo/admin-hq-staging/secrets/`;
  - generates the policy signing key once. Only its public key is mounted;
  - builds and signs the all-capabilities policy with the CI-built static `bin/hq-staging-policy`, rebuilding it only when the capability set, purposes or scope change, or 30 days before expiry. The version always increases;
  - fills one read-only volume per container, owned by uid 100;
  - writes each service's Compose override. `lib.sh` `svc_compose` picks the override up.

  If a service cannot become healthy with its admin channels on, its override is moved aside (`*.disabled`) and the service is started without it. The next deploy retries.
- **Purposes**: `deploy/platform/settings/hq-staging-purposes.txt`. **Governance reference**: `KARRYAM-OWNER-DECISION-2026-12-05-STAGING-HQ-CONTROL`. **Analytics**: blocked.
- **Scope** comes from four GitHub variables: `STAGING_HQ_ADMIN_MARKET`, `STAGING_HQ_ADMIN_ORGANIZATION`, `STAGING_HQ_ADMIN_ZONES` and `STAGING_HQ_ADMIN_TENANTS`. Set them to the values of HQ's `karryam-admin.env` `KARRYAM_ADMIN_*`. Until all four are set, the hooks report `HQ_ADMIN_SCOPE_MISSING` and change nothing.
- **Owner command channels** switch on only for an owner whose settings file names its own `<PREFIX>_ADMIN_CONTEXT_KEYS_FILE`. That file holds the owner's authorization-context public keys, which are an owner approval key, never generated here. Without those keys, `admincommand.Runtime` refuses to start.
- **Not covered yet:**
  - Vendor: its staging network is host-provisioned.
  - Pricing, Taxi legacy reads, media cases, notification campaigns, finance reports, support chats and event ingress: each needs its own credential format on the owner side.
  - Analytics.

## Revocation

HQ deactivation is the primary control: a deactivated or suspended HQ staff member gets no new assertion, so nothing reaches the bridge. The bridge's `admin_revocations` list stays as an emergency brake for a staff member or session that must be cut off before their current short-lived assertions expire. It is still checked on every request; nothing fills it automatically.

## Owner services

Every owner on `shared/go/admincommand` (customer, taxi, dispatch, hauling, fleet, wallet, referral, support, vendor, verification, notification, partner) accepts a command without an approval. A carried HQ approval still arrives through the unchanged `Approval` contract: approver is not the executor, bound to the exact intent digest, approved within 24 hours. `TestPostgresOwnerCommandBridgeMTLSRoundTrip` and its vendor and referral variants drive a real owner `admincommand.Handler` and check the owner ledger records the HQ approver.

Bridge-originated commands no longer also require the owner's native operator grant tables:

- `shared/go/admincommand` (commands) and `shared/go/adminowner` (resource reads and case authority) no longer call `adminowner.StaffAuthorizer`. The interface is deprecated and kept so existing implementations compile.
- **Wallet** (`payment-wallet-service/internal/features/admincommands`): `finance_role_grants` are not consulted for bridge commands, and no HQ approval is needed. Wallet's own rule still runs as `hqApprovalSatisfies`: an active `finance_approval_policies` row must govern the operation, and unless that policy allows self-approval the executing staff member (and a carried HQ approver) may not be the person who requested the refund, reversal, settlement or withdrawal. A carried approval must come from someone other than the executor. Money moves only through the refund pipeline, ledger, history, audit, events and Paystack transfer path, all unchanged. Holder controls (restrict, unrestrict, adjust, PIN reset) run without an approval; migration `000026_wallet_adjustment_optional_approval` lets `wallet_adjustments` record an adjustment with no approver.
- **Vendor**: the bridge executor no longer requires HQ staff to be enrolled in vendor staff IAM. Vendor's IAM (`vendor_staff`, roles, assignments) stays in full for vendor businesses' own staff, who never come through the bridge.
- **Support** and **Referral**: their executors no longer call `RequireMutationGrant`, so `support_admin_staff_grants` and `referral_admin_staff_grants` are not consulted for bridge commands. Staff without the HQ execute permission are denied (`ErrDenied`) even with every native grant on file (`TestSupportSecureAdminOwnerBoundary`, `TestReferralSecureAdminOwnerBoundary`). The owner state machines, version fences, approvals and audit are unchanged.
- **Verification**: follows HQ authority the same way (KG3); `TestVerificationSecureAdminOwnerBoundary` denies staff without the HQ execute permission.

## Pricing (Wave 2, KG5)

Pricing has a bridge path (`pricing.*` capabilities to `/internal/pricing/v1/admin`), behind `ADMIN_PRICING_WRITES_ENABLED`, off by default.

- **No HQ approval is required on Pricing writes.** All Pricing writes are R3 or R4 (draft, update, submit, approve, reject, activate, rollouts, market freeze and unfreeze, and the geography change lifecycle). The HQ staff member with the permission runs them; `409 approval_required` is gone. If the body names an `approval_id`, the staff assertion must carry that `hq_approval` (requested by the actor, approved by someone else), else `409 approval_unusable`.
- **Pricing's own four-eye rule stays.** Every request from `admin-backoffice-service` is HQ-authorized (`operators.HQAuthorized`), so Pricing does not consult `pricing_operators`, with or without an approval. Pricing's internal workflow is unchanged: `pricing_reject_self_approval` means the staff member who submitted a policy version or geography change cannot approve it, so a second HQ staff member performs Pricing's separate approve step. One staff member can draft, submit and (once approved) activate, but not approve their own change. This is Pricing's own process, not a bridge approval.
- **Consumed once in the bridge, when carried.** Before calling Pricing the bridge records a named approval in `admin_hq_approvals` (`kind = 'PRICING'`, `source = 'HQ'`, migration `009_pricing_hq_approvals.sql`), bound to the capability, target, actor and exact payload, and consumes it for the command's idempotency identity. A retry of the same command replays (Pricing answers from its idempotency store); any other reuse answers `409 approval_unusable` before Pricing is called. Without the approval database (`ConfigurePricingApprovals`) only writes that name an approval are blocked.
- **Forwarded to Pricing, when carried.** The payload carries `hq_approval_id` and `hq_approver_ref`; Pricing records the HQ approver as the four-eye decider. Without them, the staff member performing the approve step is the decider. It keeps `pricing_reject_self_approval` (the HQ approver may not be the person who submitted the version or change), scheduled activation, idempotency, the policy state machine and audit (audit rows record the HQ approval). Any other caller sending these fields is refused.
- **New capabilities (KG5).** Geography reads (`pricing.geography.read`), the geography change lifecycle (`pricing.geography.edit`, `.approve`, `.activate`), quote reads and the shadow summary (`pricing.quote.read`). Bridge callers stay limited to their delegated market.
- The ops CLI (`pricingctl`) keeps using the operator register.

## Tests

- `internal/security/hq_approval_test.go`: accepted approval; wrong requester; approver equals actor; expired; longer than 24 hours; approved in the future; bad id, digest or time; unknown field.
- `shared/go/admincommand/hq_control_test.go` (`TestNoOwnerActionRequiresASecondApproval`): no action in any spec requires an approval; a command validates without one; a malformed carried approval is refused.
- `internal/features/ownercommandops/service_test.go`: for a named approval: missing, mismatched id, wrong requester, approver equals actor, expired, too long, future, no digest; approver cannot execute; accepted with the owner receiving the HQ approver; single use; `source = 'HQ'`; audit; immutability; retired bridge-local row never consumed; a command without an approval is confirmed and the owner receives none.
- `internal/bridge/owner_command_test.go`: propose and decide answer 410; a named approval not on the assertion answers 409; approver executing answers 401; a tampered body with the same signed assertion answers 401 before the owner is called; owner ledger records the HQ approver.
- `internal/bridge/hq_test.go` and `hq_simulator_test.go`: campaign and export without an approval, carried approvals from HQ, 410 on the retired routes.
- Role cases across taxi, resources, media and analytics: HQ's role without the permission is denied; `hq_staff` with the permission is allowed.
- `cmd/hq-staging-policy/policy_test.go`: the staging policy verifies, enables every bridge capability as the bridge checks it, and only permissions decide.
- `payment-wallet-service/internal/integration/zz_admin_section13_test.go`: an approver with no native finance grant acts, with or without an HQ approval; an HQ approval by the requester, and the requester approving their own reversal, are refused. `zz_admin_holder_controls_test.go`: adjustment and PIN reset run without an approval; a self-approval is refused.
- `internal/bridge/pricing_test.go` (`TestPricingBridgeRequiresConsumesAndForwardsHQApproval`): a write without an approval reaches Pricing with no HQ fields; a mismatched or uncarried approval id is refused; a carried approval is consumed once, replays for the same command and is refused for another; Pricing receives `hq_approval_id` and `hq_approver_ref`.
- `pricing-service/internal/integration/hq_admin_test.go`: the HQ-approved policy lifecycle with no operator rows, the requester refused as approver, the HQ approver recorded; `TestHQStaffRunPolicyLifecycleWithoutHQApproval` (draft, submit and activate without an approval, the submitter refused as approver, a second staff member approves); the geography change lifecycle; market-scoped quote reads and shadow summary.
