# Centralized Admin control of KarryAm: build plan

Written 2026-12-05. This plan follows the audit in `hq-alignment-audit-2026-12-05.md` and the owner's decisions on it.

## Owner decisions (2026-12-05)

1. **Everything is visible and manageable from Centralized Admin (HQ).** Every KarryAm service is readable and manageable through the KarryAm admin. Capabilities are switched on (active) on staging.
2. **HQ has the final say, but services keep their own process.** An HQ approval authorizes an action. The owning service still runs its normal process: state machine, validation, idempotency, ledger, Paystack, refund pipeline, dispute lifecycle. For example, an approved refund goes back to the wallet through the wallet's own refund process. HQ never writes around a service.
3. **Chain of command.**
   - HQ (Centralized Admin) is the boss.
   - The KarryAm admin (inside HQ) is the manager: it carries HQ's commands.
   - The admin back office (the bridge, in KarryGo) is the executor: it executes the command in the owning service.
   - HQ never talks to a KarryAm service directly.
4. **Departments decide who does what.** The right HQ department manages each area. Marketing runs referral campaigns, including duration, leaderboard, rewards, and terms and conditions. Upper tiers (SUPER, EXECUTIVE) and the EXECUTIVE and MANAGEMENT departments can see and manage everything.

## Contracts pinned by this plan

### C1. HQ KarryAm sections (module `karryam`)

Registered with `registerDepartmentOwnership` in `central-admin-api/src/shared/auth/effective-access.js`. Department Team Leads and Managers get EDIT on every section their department owns. Ordinary staff get the staff mode.

| Section | Owning departments | Staff mode | Covers |
|---|---|---|---|
| `karryam/verification` | VERIFICATION | VIEW | Verification cases for every subject type, and decisions |
| `karryam/referral` | MARKETING | EDIT (draft) | Referral programme, campaigns, leaderboard, terms, rewards, fraud flags |
| `karryam/campaigns` | MARKETING, SOCIAL_MEDIA | VIEW | Notification campaigns (`karryam.campaign-intent.v1`) |
| `karryam/support` | CUSTOMER_CARE | EDIT | Support cases, disputes, chats, SOS |
| `karryam/customers` | CUSTOMER_CARE | VIEW | Customer accounts and user control |
| `karryam/finance` | FINANCE | VIEW | Wallets, payments, refunds, withdrawals, settlements, payouts |
| `karryam/pricing` | FINANCE | VIEW | Pricing policies, geography, quotes |
| `karryam/operations` | OPERATIONS | VIEW | Bookings, trips, dispatch, hauling, taxi, fleet |
| `karryam/providers` | OPERATIONS | VIEW | Riders, drivers, truck providers and their vehicles |
| `karryam/vendors` | OPERATIONS | VIEW | Vendors, branches, catalogues, vendor orders |
| `karryam/platform` | DEVELOPMENT | VIEW | Integration health, sync, notifications delivery |
| `karryam/analytics` | MANAGEMENT | VIEW | Reports and analytics |

The EXECUTIVE and MANAGEMENT departments own every `karryam/*` section, so their leaders hold EDIT on all of them. The SUPER and EXECUTIVE tiers receive EDIT on every `karryam/*` section.

### C2. Approval rule

- **When an approval is needed:**
  - Any KarryAm command marked `requires_independent_approval`.
  - Any command of risk R3 or R4.
  - Every owner action with `RequiresApproval` (`shared/go/admincommand`).
- **Who may approve:** a different HQ staff member from the requester. The approver must:
  - hold EDIT on the same section;
  - be a Team Lead or Manager of an owning department, or SUPER or EXECUTIVE tier;
  - have a recent MFA step-up.
- **Commands that need no approval** run when the requester holds EDIT on the section.
- **Approval lifecycle:**
  - The approval is single use, bound to the exact command digest, and expires within 24 hours.
  - The requester executes after approval.

### C3. HQ delegation claims

- **central-admin-api to product-integration-core** (`cf-hq-delegation+jwt`). Two claims are added:
  - `sections`: the staff member's effective grants for the product's module, as `[{"s":"verification","m":"EDIT"}, ...]`.
  - `approval` (only on `operation.submit`):

    ```json
    { "id": "<uuid>", "requester": "<staff id>", "approver": "<staff id>",
      "approved_at": <unix s>, "expires_at": <unix s>,
      "command_digest": "sha256:<hex of C.digestOf(command)>", "section": "<section>" }
    ```

- **PIC checks** before it forwards:
  - `approval.requester == sub`
  - `approval.approver != sub`
  - `command_digest == digestOf(body)`
  - the approval has not expired

  PIC then copies `sections` and `approval` into the product delegation (`cf-product-delegation+jwt`).

### C4. KarryAm admin to the bridge

- **Permissions come from HQ sections.** The KarryAm admin computes the bridge permissions from `sections`, using one section-to-module table. VIEW gives the module's READ capabilities; EDIT adds its COMMAND capabilities.
- **Removed:**
  - the role map (`KARRYAM_ADMIN_ROLE_MAP`) and the local permission list stop deciding permissions;
  - the local approval commands (`karryam.governance.approval.*`);
  - the certification script gate.
- **Approval travels in the staff assertion.** The Ed25519 staff assertion carries a new claim `hq_approval`:

  ```json
  { "approval_id": "<uuid>", "requester_ref": "<staff id>", "approver_ref": "<staff id>",
    "approved_at": "<RFC3339>", "expires_at": "<RFC3339>", "command_digest": "sha256:<hex>" }
  ```

- **The role sent** is `hq_staff`. The bridge authorizes on the `permissions` claim.

### C5. Bridge and owner services

- **The bridge accepts HQ's approval.**
  - It checks that `hq_approval.requester_ref == sub` and `approver_ref != sub`, that the approval has not expired, and that the submission's `approval_id` equals `hq_approval.approval_id`.
  - It records the approval as an APPROVED row with source `HQ`, and consumes it in the same transaction that begins the operation.
  - Owner services then receive `Approval{ApproverRef: <HQ approver>}` exactly as today.
- **Local approvals stop.** The bridge's own Propose and Decide routes are refused (HTTP 410 `approval_moved_to_hq`), and so are the `hqops` campaign and export approvals.
- **Signed access policies stop being a second role system.** They keep only:
  - transport;
  - scope;
  - which service owns which capability;
  - the switch that turns each capability on.

  The staging policy turns every capability on.
- **Owner services keep their checks.** They still verify that an approval is present, that the approver is not the executor, and that it is bound to the command. Wallet and pricing local approval checks accept the HQ approval carried on the command; their own process (ledger, refund pipeline, Paystack) runs unchanged.

### C6. Verification intake (KarryGo)

- **Origin fields on every case.** Every verification-compliance case carries:
  - `product = "karryam"`
  - `source_service`
  - `subject_type`, one of: COMPANY, VENDOR, VENDOR_BRANCH, BRAND, DISPATCH_RIDER, TAXI_DRIVER, TRUCK_PROVIDER, VEHICLE
  - `subject_id`
  - `organization_id` (optional)
- **Who submits.** Dispatch, taxi and hauling submit provider and vehicle cases when onboarding completes.
- **How decisions return.** Each decision goes back to the owning service as a signed callback, and the service applies it through its own state machine.
- **What the bridge exposes:**
  - list and get for every case type;
  - an outcome feed;
  - the decide command (approve, reject, request more information, suspend). Approve and suspend need an HQ approval.

### C7. Referral campaigns (KarryGo referral-service)

- **A campaign carries:**
  - code and name;
  - audience (CUSTOMER, DRIVER, BOTH) and market scope;
  - start and end dates, which set the duration Marketing chooses;
  - a budget;
  - reward rules: referrer bonus, welcome credit, driver commission in basis points, qualification jobs, window days, milestones;
  - terms and conditions with acceptance tracking;
  - a leaderboard: metric, size, prizes text, and visibility.
- **Status lifecycle:** DRAFT, SCHEDULED, ACTIVE, PAUSED, ENDED.
- **Versioning and rewards:**
  - Editing a campaign creates a new version; an active version never changes.
  - A reward follows the campaign version in force when it was earned.
  - Outside any active campaign, today's server settings still apply.
- **Approvals:** activation, budget increase and early end need an HQ approval from a Marketing leader.

## Work streams

### Wave 1 (parallel)

| Stream | Repository | Scope |
|---|---|---|
| INT | KarryGo | Merge `origin/staging` into local `staging`. Renumber local migrations that collide with ones already applied on staging. |
| HQ1 | Centralized Admin | Do three things in `central-admin-api` and product-integration-core: <ul><li>add the sections (C1);</li><li>build an HQ product action request module (create, approve or reject, execute) that follows C2;</li><li>add the delegation claims (C3), with PIC verification and pass-through.</li></ul> |
| HQ2 | Centralized Admin | Make the KarryAm admin pass HQ's sections and approvals through to the bridge (C4). Remove its own approvals and role decisions. Turn on all commands for staging. |
| KG1 | KarryGo | Make the bridge accept HQ approvals and authorize by HQ permissions (C5). Make wallet and pricing accept the HQ approval while keeping their own process. Use the staging policy that turns everything on. |
| KG2 | KarryGo | Build referral campaigns, leaderboard and terms in referral-service (C7), plus the bridge capabilities that expose them. |
| KG3 | KarryGo | Route all verification into verification-compliance (C6): origin fields, provider and vehicle intake, decision callbacks, and bridge capabilities. |

### Wave 2

| Stream | Scope |
|---|---|
| HQ3 | One verification inbox in HQ, fed by the KarryAm admin. Delete the legacy direct-database dispatch module and its secret. |
| HQ4 | Referral campaign section under Marketing in HQ: drafts, revisions, approvals and leaderboard view. |
| HQ5 | Re-pin the bridge contract in the KarryAm admin after KG1 to KG3, and map the new capabilities to sections. |
| KG4 | Fill the visibility gaps listed in section 4 of the audit, service by service, and expose them through the bridge. |
| KG5 | Pricing: geography admin API, quotes and shadow summary reads, with approvals carried from HQ. |
