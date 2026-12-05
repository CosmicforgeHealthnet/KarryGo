# referral-service

The referral programme's rules engine: every customer and driver gets a code,
sign-ups with a code become referrals, and paid jobs earn the referrer rewards
while the referrer is active. It **never holds money** — it decides, and asks
`payment-wallet-service` to credit or take back referral balances.

- HTTP: `:8114`, API base `/api/v1/referrals`, internal routes under
  `/internal/referral/v1`.
- Local Postgres `5450` (`referral_service`), optional Redis `6391`.
- Module `cosmicforge/logistics/services/referral-service`.

## How it learns things

It never reads another service's database. Each service announces facts
through a transactional outbox and a signed relay (`shared/go/outbox`,
`shared/go/referralcontract`):

| Event | Producer | Meaning |
|---|---|---|
| `identity.customer.registered.v1` | customer-service | A customer account was created (or backfilled), with hashed phone/email/device and any referral code. |
| `identity.provider.registered.v1` | hauling, dispatch, taxi | The same for a driver account. |
| `identity.provider.onboarding_completed.v1` | hauling, dispatch, taxi | A driver became fully approved (approval sweep in each service). |
| `finance.job.settled.v1` | payment-wallet-service | A ride, delivery or haul was paid out, with its platform fee and completion time. |
| `finance.job.settlement_reversed.v1` | payment-wallet-service | A paid-out job was refunded or reversed. **No producer yet**: the wallet cannot refund after payout today. |

Each event type is pinned to the service that owns the fact (a taxi service
cannot report a hauling sign-up or a paid job). Delivery is at-least-once;
every effect is keyed by business identity (job, referral, person), never by
event id, and is deduplicated three times: the inbox, the reward ledger's
unique idempotency key, and the wallet's own key.

Identifiers arrive only as keyed hashes (`REFERRAL_IDENTITY_PEPPER`, the same
in every producer). Accounts with the same phone (then email) hash are one
person with one code.

## The rules, briefly

- The reward follows the **referred** person's account type.
- **Customer referral:** the referred customer gets a ₦200 welcome credit and a
  first-booking credit (spend-only). Their first paid booking qualifies the
  referral; the referrer earns ₦500 if they were active when it happened.
- **Milestones:** the referrer's 5th qualified customer referral pays a
  free-delivery credit (spend-only), the 10th pays ₦7,500 and the Power User
  badge. Each is granted once, ever; only referrals in good standing count.
  The money is activity-gated like any referral income; the badge is not.
- **Driver referral:** commission on the driver's first 5 paid jobs is held;
  once the driver is approved and has done 5 jobs, the referral qualifies, the
  held commission is released, the driver gets a ₦500 welcome credit, and a
  90-day window opens. Jobs *finished* inside the window pay the referrer 10%
  of the platform's fee.
- **Active referrer:** 5 paid bookings (as a customer) or 10 paid jobs (across
  driver accounts) in the 30 days before the job finished. Judged per job, an
  hour after it arrives (late events count). Inactive means that reward is
  lost, not deferred.
- **Refunds:** a refunded job takes back exactly what it earned (a partial
  refund takes back the commission on the refunded part of the fee). A fully
  refunded qualifying booking un-qualifies the customer referral until the
  next genuine booking; a qualified driver track keeps its window. Take-backs
  reach the wallet only after the credit they undo, and may push a balance
  below zero. Every 3rd reversed job on one referral puts it under review.
- **Fraud checks:** self-referral, a second code for someone already referred,
  phone/email conflicts, a sign-up on the referrer's device (or on the device
  of another person they referred — the referral is held), a job between the
  referral's two people (earns nothing), and a bank account used by more than
  one person (cash-outs stop until reviewed).

All amounts and thresholds are settings (see `.env.example`).

## HTTP

| Route | Who | Purpose |
|---|---|---|
| `GET /api/v1/referrals/codes/:code` | anyone (rate limited) | Is this code valid? Sign-up screens only; reveals nothing about the owner. |
| `GET /api/v1/referrals/me` | a customer or driver login token | My code, share link, standing, qualified referrals and badge. |
| `POST /internal/referral/v1/events` | the producers above, HMAC-signed | Receive relayed events. |
| `POST /internal/referral/v1/withdrawal-eligibility` | payment-wallet-service | May this driver cash out referral earnings now? Records the destination bank account's hash. |
The following compatibility routes are disabled unless
`REFERRAL_LEGACY_ADMIN_ENABLED=true`; they are not the Secure Admin boundary.

| `GET /internal/referral/v1/activity/:actorType/:actorId` | admin callers | Paid jobs in the activity window. |
| `GET /internal/referral/v1/admin/accounts/:actorType/:actorId` | admin callers | Everything about the person behind an account. |
| `GET /internal/referral/v1/admin/flags?status=open` | admin callers | Review flags. |
| `POST /internal/referral/v1/admin/flags/:id/resolve` | admin callers | `{"outcome": "cleared" \| "upheld"}` |
| `POST /internal/referral/v1/admin/persons/:id/{freeze,clear,block}` | admin callers | Hold, release or remove a person. |
| `POST /internal/referral/v1/admin/referrals/:id/{freeze,clear,disqualify}` | admin callers | Hold, release or invalidate a referral. |
| `POST /internal/referral/v1/admin/rewards/:id/reverse` | admin callers | Take back one reward. |
| `GET /internal/referral/v1/admin/reconciliation` | admin callers | Accounts whose postings disagree with the wallet. |

Every admin action needs `performed_by` and `reason` in its JSON body, is
recorded in `referral_admin_actions`, and never moves money directly.

Secure Admin uses the default-off, independently credentialed owner routes:

- `GET /internal/referral/v1/admin-owner/resources/:kind` and `/:kind/:id`
- `POST /internal/referral/v1/admin/commands`
- `GET /internal/referral/v1/admin/commands/:kind/:id` and `/:kind/:id/:key`

These routes additionally require a current signed owner context, exact five-part
scope, the delegated Centralized Admin (HQ) permission, source version, stable
idempotency identity, immutable audit/receipt and an independent HQ approval
where the action declares it. Bridge commands do not consult
`referral_admin_staff_grants` (KG1). No production context is installed by
migration.
`disqualify` and `block` accept `"reverse_paid": true` to also take back
rewards already paid. All internal routes require an HMAC service signature
with a fresh nonce.

## Campaigns (HQ Marketing)

Marketing in Centralized Admin runs campaigns through HQ, the KarryAm admin
and the admin bridge; the commands land on this service's owner command
ledger (`referral.admin-command.v1`). A campaign is a case (`case_ref` = its
code, e.g. `DEC_DOUBLE`) under the programme subject `programmes/karryam`, so
one signed owner context governs every campaign.

- **Lifecycle:** DRAFT -> SCHEDULED -> ACTIVE <-> PAUSED -> ENDED, CANCELLED
  from DRAFT or SCHEDULED. The `campaign-schedule` worker starts a scheduled
  campaign at its start time and ends any campaign at its end time (the
  running period closes at the campaign's own end time).
- **Versioning:** every edit (`UPDATE_CAMPAIGN_DRAFT`, `PUBLISH_CAMPAIGN_TERMS`)
  appends an immutable configuration version; versions, terms, lifecycle
  events, terms acceptances and closed running periods are append-only
  (database triggers). An ACTIVE campaign cannot be edited; pause it, edit,
  then `ACTIVATE_CAMPAIGN` (approval) to put the new version live.
  `RESUME_CAMPAIGN` keeps the approved version. Editing a SCHEDULED campaign
  returns it to DRAFT.
- **Approvals:** `SCHEDULE_CAMPAIGN`, `ACTIVATE_CAMPAIGN`, `END_CAMPAIGN` and
  `INCREASE_CAMPAIGN_BUDGET` need an independent HQ approval.
- **Rewards:** a reward earned inside a running period of a campaign whose
  audience (CUSTOMER / DRIVER / BOTH, by the referred person's account type)
  and markets match uses that campaign version's amount, and the reward row
  records `campaign_code` + `campaign_config_version`. Unset rules, and
  everything outside a campaign, use the settings in `.env` unchanged. Earning
  time is the job's completion for bonuses and commission, the moment a track
  opens for sign-up credits, qualification for the driver welcome credit and
  window, and the moment a milestone is reached. Markets match the account's
  `location_state` (trimmed, lower-cased, spaces as `-`); a market-scoped
  campaign never matches an unknown market. Every existing rule (activity,
  holds, fraud, idempotency, refunds) still applies.
- **Budget:** spend is the net of campaign-priced rewards that were not
  rejected (take-backs carry the campaign). A reward is campaign-priced only
  if its whole amount fits the remaining budget; otherwise it gets the
  standard amount and the campaign is marked `budget_exhausted_at`.
  `INCREASE_CAMPAIGN_BUDGET` clears the mark.
- **Terms:** HQ publishes versioned terms with their SHA-256; when a campaign
  requires acceptance, referrer rewards (bonus, commission, milestones) use
  campaign amounts only for referrers who accepted the live terms version.
  Credits for the people they bring in are never gated.
- **Leaderboard:** `QUALIFIED_REFERRALS` (referrals qualified inside the
  campaign's running periods) or `REWARD_KOBO` (net campaign-priced referrer
  rewards), top 1-50, `PUBLIC` (shown in the apps with masked codes) or
  `HQ_ONLY`. One SQL definition (`referral_campaign_leaderboard`) serves both.

App routes (customer or driver login token): `GET /api/v1/referrals/campaigns`,
`GET /campaigns/:code/terms`, `POST /campaigns/:code/terms/acceptance`
(`{"terms_version": n}`), `GET /campaigns/:code/leaderboard`.

Admin reads (owner resources), each within the snapshot's 16-item caps:
`programmes`; `campaigns` (label = name; codes, UTC times, content digests,
budget, versions and the 9 reward rules; lifecycle timeline);
`campaign-performance` (budget use, rewards, referrals attributed and
qualified, terms acceptances); `campaign-leaderboards` (header: metric,
visibility, entries, size, pages) and `campaign-leaderboard-pages`
(`<code>:<page>`, ten ranks per page as `entry_01`..`entry_10` =
`<rank>:<person id>:<metric>`). Free text never crosses the admin boundary; HQ
authored it and verifies it by digest. Native grants: `referral.campaign.manage`,
`referral.programmes.read`, `referral.campaigns.read`,
`referral.campaign_leaderboards.read`, `referral.campaign_performance.read`.

## Background workers

| Worker | Default interval | Job |
|---|---|---|
| reward-decisions | 30 s | Decide "was the referrer active?" once each reward's hour is up. |
| wallet-posting | 10 s | Post approved rewards and take-backs to the wallet (retries with backoff). |
| window-expiry | 1 h | Mark ended 90-day driver windows. |
| wallet-reconciliation | 24 h | Compare every account's postings with the wallet's ledger. |
| nonce-prune | 10 min | Forget expired request nonces. |
| campaign-schedule | 30 s | Start scheduled campaigns and end campaigns past their end time. |

All state is in Postgres; any number of replicas can run them.

## Running locally

```bash
bash scripts/bootstrap_services/referral-local-bootstrap.sh
```

```bash
cd services/referral-service && go run ./cmd
```

Copy `.env.example` to `.env` first and fill in the secrets. Producers switch
their feeds on with their own `*_REFERRAL_FEED_ENABLED` (or, for the wallet,
`PAYMENT_WALLET_REFERRAL_OUTBOX_ENABLED`) settings, and existing accounts get
codes by running each service's `go run ./cmd/referral-backfill` once.

## Tests

The PostgreSQL suite skips unless `REFERRAL_TEST_DATABASE_URL` names a
database whose name contains `test`. It truncates every table, and packages
share one database, so run it serially:

```bash
REFERRAL_TEST_DATABASE_URL='postgres://user:pass@localhost:5432/referral_test?sslmode=disable' go test -p 1 ./...
```

## Not built yet

- App screens (referral dashboard, campaigns, sharing, wallet display) and an
  admin console (the admin API and campaign commands are here). Prize
  fulfilment is outside the service (prizes are text).
- A producer for `finance.job.settlement_reversed.v1`.
- Customer cash-out of referral earnings (needs customer identity checks).
- Vendor shop orders do not count as paid jobs.
