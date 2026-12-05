# KarryAm admin alignment with Centralized Admin (HQ): audit and plan

Written 2026-12-05. Read-only audit of:
- Centralized Admin (`CosmicforgeHealthnet/centralize-admin`, branch `staging` at `5c44e90`)
- this repository (`staging`)

No code was changed by the audit.

## The rule

Centralized Admin (HQ) is the single authority for staff, sign-in, roles, permissions and approvals. Two admins sit between HQ and KarryAm, and neither should run its own separate authorization:
- **KarryAm admin**, inside HQ (`services/karryam-admin`)
- **Admin bridge**, in this repository (`services/admin-backoffice-service`)

The path is always:

HQ -> KarryAm admin (in HQ) -> admin bridge (KarryGo) -> KarryAm service, and back the same way.

HQ never talks to a KarryAm service or database directly.

Three goals follow from that rule:
1. **One verification section in HQ.** Every verification request lands there labelled with its origin (product, service, subject type), and HQ staff decide it with HQ's staff, roles and approval flow.
2. **HQ can see everything in KarryAm, and manage what is appropriate.** This includes users, verification, bookings, wallet, support, vendors, fleet, pricing and referral.
3. **Referral campaigns are authored in HQ by Marketing.** That covers the campaign itself, its terms and conditions, its reward rules and its activation, all pushed through the two admins to the referral service.

## 1. What HQ already has

| Concept | Where in HQ |
|---|---|
| Staff | `AdminUser`: tier, department, status, team lead. Invite, deactivate and delete through `/api/hrm/accounts` |
| Sign-in | Sessions in `AdminSession`, TOTP MFA, 5-minute step-up (`requireRecentMfa`), lockout |
| Roles | Department defaults plus explicit section grants (`effectiveGrants`, `AdminSectionGrant`, `requireSection`) |
| Product access | Explicit per-product grants in product-integration-core (`hq_product_admin_grants`), scoped by market, organization, zone and tenant. Tier never grants product access |
| Approvals | No single engine. Each module implements approver-differs-from-author plus step-up plus a recorded decision: advertising execution, email campaigns, social posts, verification (`requireDifferentReviewer`), mail break-glass |
| Audit | `createAuditLog` -> `AuditLog`, plus `AdminAuthEvent` |
| Verification section | `src/modules/verification`. A legacy HealthNet-only queue that writes the HealthNet database directly, plus per-product tabs that read product cases live. These were built for CF Meet and store nothing in HQ |
| Marketing | Department permissions (`marketing:workspace`, intelligence, advertising roles). Email campaigns with revision, snapshot and approval. There is no referral concept anywhere in HQ |

## 2. Where KarryAm runs its own authorization today

### KarryAm admin, inside HQ
It takes the staff identity and the coarse grant from HQ. It has no staff or session tables. But it adds its own layers:
- **Role map:** translates HQ roles to bridge roles with its own table (`KARRYAM_ADMIN_ROLE_MAP`).
- **Permission list:** decides the permissions it asserts to the bridge from its own capability list, not from HQ grants.
- **Signing key:** signs the staff assertion with its own key, using a fixed assurance value.
- **MFA:** re-checks MFA age itself.
- **Own approvals:** two-person approval (`karryam.governance.approval.propose/decide/revoke`), a two-reviewer "certification" entered by a script with free-text names, and two-person legal holds.

### Admin bridge, in KarryGo
- **Second rule set:** a second set of roles and permissions in signed access policies (`shared/go/adminpolicy`): role-to-capability rules, purposes and per-rule scope lists.
- **Own risk tiers:** R0 to R4, with strong-assurance requirements.
- **Own approvals:** two-person approvals for 59 owner actions (`ownercommandops/approvals.go`), and separately for HQ campaigns and exports (`hqops`).
- **Own revocation list:** a staff and session revocation list filled in by hand in SQL.
- **Services that re-check:** every owner service on the shared `admincommand` contract refuses those 59 actions without a bridge approval (`contract.go`, plus an owner ledger CHECK).
- **Native staff tables:** five services keep their own staff grant tables (wallet, referral, support, vendor, verification).
- **Extra local approval checks:** wallet runs its own approval checks for money, and pricing has its own operator register and four-eye approval.

Result: one high-risk action can need up to three approvals, made by three different systems, and none of them is HQ's.

## 3. Verification today

| Subject | Decided by | Reaches verification-compliance? | HQ can see it | HQ can decide it | Origin label |
|---|---|---|---|---|---|
| Company (Fleet) | verification-compliance | Yes | Read only, no feed | Command exists, off | Implicit |
| Vendor, shop, branch, brand | verification-compliance | Yes | Read plus feed | Command exists, off | Partial (source = verification-compliance) |
| Dispatch rider | Dispatch itself (own steps, own admin login) | No | Status columns only | No | No |
| Taxi driver | Taxi itself ("approve everything" route) | No | Status columns only | No | No |
| Truck provider | Hauling itself (shell script only; no verification status at all) | No | Status columns only | No | No |
| Driver vehicles | Nothing opens the cases | Tables exist, unused | Read only | No | Authority only |

HQ side:
- **No single queue:** there is no case store and no intake contract.
- **Mismatched names:** the product tab asks for collection and command names KarryAm does not serve.
- **Decisions switched off:** every KarryAm decision is disabled.
- **Leftover direct access:** HQ still contains an unmounted module that connects straight to KarryAm's dispatch database, along with its database secret.

## 4. What HQ cannot see or manage

- **Switched off:** the bridge reaches about 15 services through 435 capabilities. Almost all of them are off by default, pending signed policies.
- **Missing in the services themselves** (the bridge has nothing to expose):
  - Dispatch: rider verification steps; rider suspend and verify.
  - Vendor: staff, roles and KYB.
  - Fleet: staff and membership suspend; payroll.
  - Wallet: restricting an individual customer or provider wallet (only company wallets); adjustments; PIN reset.
  - Notification: messages, templates and devices.
  - Support: FAQs and categories.
  - Bookings: cancel and refund.
  - API gateway: partner accounts and keys.
  - Pricing: geography and zones, quotes, cost indices.
- **Referral campaigns do not exist.** Reward amounts and rules are server settings (`services/referral-service/internal/config/config.go:125-141`). There are no campaigns, terms, versioning, dates, budget or activation. HQ Marketing has no referral section.
- **No HQ screens:** HQ has no KarryAm product screens. Notification campaigns have a contract (`karryam.campaign-intent.v1`), but nothing in HQ Marketing produces one.

## 5. Plan

Each step keeps the system working; nothing is switched on in production without its flags.

**Step 1: approvals and permissions come from HQ**
1. **HQ approval record.** In HQ, a decision on a KarryAm action is made in the relevant HQ section (verification, marketing, finance and so on) with HQ's own rules: role, section grant, "different reviewer" and step-up. Product-integration-core then issues a signed approval record bound to the exact command (approver, requester, time, command digest).
2. **KarryAm admin passes things through.** It forwards HQ's approval record and HQ-granted permissions. Its own propose/decide/revoke, certification script, role table and local permission list are removed.
3. **The bridge verifies HQ's record.** It checks HQ's signed record instead of running propose/decide. Its signed access policies stop being a second role system and keep only legitimate checks: transport, scope, and which service owns what.
4. **Owner services accept HQ's approval as the approval.** The shared contract keeps the protections "approver differs from executor" and "bound to this exact command". The native staff grant tables in wallet, referral, support, vendor and verification are retired in favour of HQ grants.
5. **Staff deactivation comes from HQ.** It replaces the hand-maintained revocation list.
6. **Pricing and wallet.** Pricing's operator register and four-eye approval, and wallet's money approval, move onto the HQ approval record. This needs a decision (see section 6).

**Step 2: one verification inbox in HQ**
1. **KarryGo:** dispatch riders, taxi drivers and truck providers submit to verification-compliance. The unused `provider_verification_records` table and the empty feature folders are there for this.
2. **KarryGo:** every case carries origin fields: `product=karryam`, the source service, subject type, subject id and organization.
3. **KarryGo:** every case type is published to HQ, including companies, drivers and vehicles. The decision commands for drivers and vehicles are added.
4. **HQ:** one verification case store fed by KarryAm admin's sync. Staff see one queue labelled by product, service and subject type, decide there, and the decision returns along the path. Outcomes are confirmed by readback.
5. **HQ:** delete the legacy direct-database dispatch module and its secret, and the dead web client.

**Step 3: full visibility.** Add the missing reads and commands listed in section 4 in their owning services, expose them through the bridge, pin them in KarryAm admin, and add HQ screens.

**Step 4: referral campaigns from HQ Marketing**
1. **referral-service:** versioned programmes and campaigns, covering reward rules, eligibility, market scope, start and end dates, budget and a terms document with acceptance tracking. Rewards then follow the active campaign version instead of server settings.
2. **referral-service:** draft, submit, activate, pause and end commands, with no local approval because the approval comes from HQ.
3. **Bridge and KarryAm admin:** carry those commands and reads.
4. **HQ Marketing:** a referral-campaign section under Marketing department permissions, following the email-campaign revision, snapshot and approval pattern.

**Step 5: pricing from HQ.** Add a geography admin API to pricing-service, expose quotes and the shadow summary, and move pricing approvals onto HQ (Step 1.6).

## 6. Decisions needed from the owner

1. **Changes in the Centralized Admin repository.** Steps 1, 2 and 4 need changes in Centralized Admin: HQ verification store, product-integration-core approval record, KarryAm admin and Marketing. That repository's rules require each piece to be committed and pushed to its `staging`. The KarryGo work so far has not been pushed.
2. **Money approvals.** Should wallet (refunds, reversals, withdrawals, settlements) and pricing still re-check approvals inside their own services after HQ approves, or is HQ's approval final?
3. **Order of work.** The proposed order is Step 1 (approvals from HQ), then Step 2 (verification inbox), then Step 4 (referral campaigns), then Steps 3 and 5.
