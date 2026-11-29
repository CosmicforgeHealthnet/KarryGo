# Fleet Sections 21-33: final engineering closure

Written 2026-11-27, round 2. This version replaces the earlier 2026-11-27 closure (whose verdicts are
superseded) after the owner decided the two open contracts, authorized the notification-backlog
reconciliation, the remaining security deployments and authenticated testing with two staff accounts.

## A. Baseline and final commits

- Starting commit: `ba1959bd` on `staging`, no concurrent work. Fleet ran `d5409a21` at migration `000105`.
- Commits this round: `9ad46a91`, `0102c77f`, `283a7b24`, `73ab7ff9`, `dd9f8681`, `0cbe08e4`, plus this
  documentation commit. Final code commit: `0cbe08e4`.

## B. Audit findings and decisions (round 2)

| Item | Finding (verified, not taken from earlier reports) | Decision | Commit |
|---|---|---|---|
| `GET/PATCH /privacy-settings` | No contract in the spec; the retention-policy store, retention executors and legal holds already exist and are enforced | Owner decision: expose only enforced controls. A versioned view over the retention store (four executor-enforced classes writable, six protected classes read-only, platform minimums and legal holds unchanged) | `0102c77f` |
| `POST /support-cases/{id}/messages` | Support/Dispute already owns organization cases and chat messages (with a per-case client-id index) but had no organization-scoped, idempotent message contract | Minimal contract in Support/Dispute (create + read-back by client id); Fleet keeps a text-free submission ledger | `9ad46a91`, `0102c77f` |
| Notification backlog | Evidence run `45973177043`: **zero** intents, Section 22/23 jobs, posting operations and escalations. The earlier "backlog since 2026-11-13" was wrong. Real defects: failed intents retried every 30 s forever; notification-service lacked all three Fleet templates | Attempt cap, maximum age with read-back before closing, templates migration 012 | `0102c77f` |
| Section 22 workers | Only wallet read-backs and Fleet-owned updates; expense posting needs an accounting service that does not exist | Enabled; no money can move | `dd9f8681` |
| notification-service OpenSSL | Own image on `alpine:3.22` with 3.5.9-r0 | Patched; deployed `73ab7ff9`, 3.5.9-r2 in build log | `283a7b24` |
| vendor-service OpenSSL | Same base, missed earlier | Patched; image build verified by Vendor CI. Deploy needs the gated vendor release (independent reviewer) | `283a7b24` |
| Dispatch websocket | Still runs `8f992eee` (pre-fix). `deploy-service.sh` refuses every Dispatch deploy until a separately reviewed change lifts the 070 hold; the 070 transition script refuses to run again now that 070-079 are applied | Not deployed: no approved post-070 procedure exists | - |
| Pairing safety | Pairing would have replaced a callee's built-in caller list | Guard added and tested; Support/Dispute lists callers explicitly, all kept | `73ab7ff9` |

## C. Exact counts

| Item | Count |
|---|---|
| New tenant routes (Sections 21-33) | 75 (72 + `GET/PATCH /privacy-settings` + support-case messages) |
| Fleet migrations | `000100`-`000106`, all reversible; staging head `000106` |
| Other migrations this round | Support/Dispute `011` (idempotent, down keeps messages); notification `012` (templates) |
| Full Fleet suite (local, real PostgreSQL) | 100 packages, 0 failures |
| govulncheck | every module in `go.work` scanned without stopping; 0 called vulnerabilities |

## D. Remaining items, by kind

| Kind | Item |
|---|---|
| External authorization | Dispatch websocket fix deployment (needs a reviewed change to the 070 deploy hold); vendor image deployment (gated vendor release with an independent reviewer); notification migration 012 on staging (notification starts with `MIGRATION=false`; needs an approved migration run) |
| Staging data dependency | The only organization is `UNDER_REVIEW`, so the Section 22/23 schedulers enqueue nothing and pre-activation rules block most operational writes until it is activated by Verification |
| Deliberately not built | `audit.recorded` (would duplicate the audit history), `security.risk_detected` (no risk engine specified) |
| Missing test evidence | `-race` (no C compiler on this host); Support/Dispute database tests run only in CI |
| Authenticated live journeys | See E |

## E. Authenticated staging testing (2026-11-28, Fleet `0f1c4894`)

Run with two accounts the owner controls, each code supplied by the owner from the inbox. A local
client kept codes, tokens and step-up references out of logs and the repository. No approval rule was
relaxed and no platform-admin access was used.

| # | Journey | Result |
|---|---|---|
| E1 | Owner sign-in (email code), organization selection | 200; organization `Cosmicforge` is **ACTIVE** (was `UNDER_REVIEW`) |
| E2 | Owner invites a staff admin; invitation resent (token rotated) | Delivered, `deliveryStatus=ACCEPTED`; the earlier link stopped working |
| E3 | Staff accepts invitation (sign-up with invitation token + email code) | 200; membership ACTIVE, `isOwner=false`, role `rol_system_admin` |
| E4 | Owner raises a `VEHICLE_LINKING` approval (rule: 1 approver, self-approval off, separation of duties on) | 201 PENDING |
| E5 | Either account decides without step-up | 403 "requires additional verification" (`approvals.decide`) |
| E6 | Owner executes before approval | 422 "has not been approved yet" |
| E7 | Owner approves own request **with** a valid step-up | 403 "You cannot approve a request you raised." |
| E8 | Staff approves with a wrong fingerprint | 409 "operation changed since it was presented" |
| E9 | Staff approves (step-up, correct fingerprint) | 200 APPROVED; one decision recorded, approver = staff |
| E10 | Same approve repeated | 409 "no longer open" |
| E11 | Execute with a payload different from the approved one | 409; the approval is **invalidated** (`payload_changed`) and cannot be used afterwards, even with the right payload |
| E12 | Second request: staff approves, owner executes | 200 EXECUTED |
| E13 | Execute again (new reference, either account) | 409 "already executed" |

Fixed and verified live: the create response for a new approval carried `createdAt`
`0001-01-01T00:00:00Z` and an empty `meta.requestId`; since `87aebf1d` it returns the stored timestamp
and the request id. By design, not changed: an execution reference used by a refused attempt is
consumed, because every attempt is recorded under its reference for the audit trail.

Operational journeys (2026-11-28, Fleet `87aebf1d`):

| # | Journey | Result |
|---|---|---|
| E14 | Create a DEPOT branch (staff admin) | 201 |
| E15 | Create a customer, primary contact and warehouse location (owner) | 201 each; the staff admin is refused 403 (CRM belongs to the CRM role) |
| E16 | Create a van asset (owner) | 201 AVAILABLE/ACTIVE; the staff admin is refused 403 (fleet role) |
| E17 | Reuse an idempotency key with a different body | 409 |
| E18 | Meter readings: 0 -> 12,000 km, then 11,000 km | first recorded and flagged `LARGE_SINGLE_JUMP`; decrease refused 409 |
| E19 | Service catalogue item: create, activate | activation refused until a capability is linked (422) and on a stale version (409); then ACTIVE |
| E20 | Private order: create, pickup and delivery stops, submit | DRAFT -> AWAITING_APPROVAL |
| E21 | Submitter approves own order | 403 "The person who submitted an order cannot approve it." |
| E22 | Owner adds the Operations role to the staff admin | 403 without step-up (`iam.access.manage`); 200 with the owner's step-up |
| E23 | Staff (Operations) approves the order | 200 CONFIRMED |
| E24 | Requests sent too quickly | 429, then accepted after the window |

Managed providers, all three services (2026-11-28/29):

| # | Journey | Result |
|---|---|---|
| E25 | Add a truck, taxi and dispatch provider (owner) | 201 each, `PENDING_PROVIDER_ACCEPTANCE`; each created in its owning service (hauling, taxi, dispatch provider ids returned) and emailed an invitation |
| E26 | Same provider again under a new key; unknown category; replayed key | 409 "already has an active organization"; 422; the original membership returned |
| E27 | Provider signs in by email in their own service and accepts | 200, association `ACTIVE` in hauling, taxi and dispatch; Fleet reads each decision back to `PENDING_SETUP` and the payment-wallet sub-wallet becomes `ACTIVE` |
| E28 | Providers register their own vehicles (MAN TGS flatbed, Toyota Corolla, Bajaj Boxer) | 201 in each service; Fleet assets created referencing each platform vehicle |
| E29 | Assign an asset to a provider who is not yet active | Refused: assignment requires an `ACTIVE` provider (message says "membership not found", a wording defect) |
| E30 | Provider sign-in by phone | 503 "cannot be sent to a phone number yet" (no SMS channel exists) |

Activation stops at the provider's platform verification (licence, documents and review in the owning
service). It is deliberately not bypassed, so asset assignment, provider suspension and reactivation,
and dispatch execution were not run.

Defects found and fixed during these journeys:

| Commit | Defect |
|---|---|
| `88adc271` | An approved company's verification projection was never re-confirmed, so 15 minutes after approval every provider and vehicle link was refused as stale |
| `b5c0f2f5` | Missing subscriptions refused all provider links although no plan exists; now governed by `FLEET_SUBSCRIPTION_BILLING_ENABLED` (default off). Payment-wallet never published subscription status changes |
| `86739c71` | Fleet and Dispatch were never paired on staging (empty secret); the pairing tool now supports a service that uses one secret both ways |
| `3f35498c` | Truck and taxi sign-in reported codes as sent when nothing could deliver them (no notification address; phones have no SMS channel); drivers paired with notification-service |
| `3abac4d7` | A refused provider request left an `INVITED` membership in the provider list |
| `6a43c373` | A saga retry overwrote the delivered invitation step with `PENDING` and labelled waiting as `RECONCILIATION_REQUIRED`. Tests pass; NOT yet deployed (see 07) |

Not run: provider activation and everything after it (platform verification), money movements (no
real-money transfers on staging), and observing Section 22/23 worker output.

## F. Verdicts

| Verdict | Answer | Evidence or blocker |
|---|---|---|
| **SECTIONS_21_33_ENGINEERING_COMPLETE** | **YES** | Every mandatory route, contract, event, permission, worker and recovery path implemented and tested; the two former contract gaps are built (B, 02) |
| **SECTIONS_21_33_RELEASE_GATES_GREEN** | **YES** | Every workflow green on the final code commit `0cbe08e4` (G) |
| **SECTIONS_21_33_STAGING_INTEGRATION_COMPLETE** | **PARTIAL** | Done: deployed `0cbe08e4`/`73ab7ff9`, migrations applied, privacy settings and support messages live and protected, Support/Dispute paired, Section 22/23 workers on. Not done: notification migration 012 not applied; no active organization, so workers have nothing to process; Dispatch and vendor security images not deployed (authorization) |
| **SECTIONS_21_33_LIVE_E2E_CERTIFIED** | **PARTIAL** | Certified live (E1-E30): authentication, invitation, approval and order separation of duties, CRM, assets, service catalogue, private orders, and adding, provisioning and accepting providers in all three services. Not run: provider activation onward (platform verification), money movements |

## G. CI on the final code commit `0cbe08e4`

| Workflow | Run | Result |
|---|---|---|
| Section 31 mandatory acceptance (gofmt, govulncheck over every module, full module suites) | `45985568691` | success |
| Vendor Sections 46-48 gates (incl. vendor image build, OpenSSL 3.5.9-r2) | `45985569083` | success |
| Deployment safety acceptance (incl. pairing tests) | `45985568732` | success |
| Customer V4 backend certification | `45985568758` | success |
| Admin bridge Sections 2-5 / Admin 16-38 / Admin owner reads and Dispatch safety | `45985568705`, `45985568697`, `45985568849` | success |
| Fleet authentication v2 / Partner Web split / Email branding | `45985568807`, `45985568709`, `45985568708` | success |
| Deploy staging (automatic) / read-only evidence | `45985568753`, `45988729997` | success |

The first push (`73ab7ff9`) failed Section 31 and the Vendor gate only on gofmt of two new files, fixed in `0cbe08e4`.
