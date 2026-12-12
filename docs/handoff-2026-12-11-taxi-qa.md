# Handoff — 2026-12-11 — Taxi QA session

Written for the next agent picking this up cold. Everything below is either
verified fact or explicitly labelled as not-yet-verified. Nothing is committed.

Repo: `/Users/mgenius/Desktop/DEVELOPEMENT/karrygo`
Branch: `staging`, HEAD `a1ebd9c8`
Staging: `https://api-gateway.staging.karryam.com`, server `root@173.249.30.55`

---

## 0. Hard rules in force (do not violate)

- **Never add a `Co-Authored-By: Claude` trailer to a commit.** Project rule.
- **Never run tests against `localhost:5432`.** Use the disposable cluster
  described in section 5.
- UI changes must be verified on the physical Android device with
  `adb ... exec-out screencap`, not golden renders.
- Deploys to staging are done by hand with the user's approval.
  `driver-dispatch-delivery-service` and the staging-tip gateway must not be
  deployed.

## 1. Device access

One physical Honor JDY-LX2 (Android 16) with both apps installed.

**The adb transport id changes constantly.** Re-read it every time:

```bash
adb devices -l        # take transport_id from the output
adb -t <id> ...
```

It was 3767/3768 earlier today and 5192 later. If two rows appear for one
phone that is a duplicate mDNS registration; `adb kill-server && adb start-server`
clears it.

**Never use `adb shell monkey` to switch apps.** `monkey -p pkg -c LAUNCHER 1`
launches the app *and injects one random event*. That random tap accepted a
ride offer by itself during this session and invalidated a test. Use:

```bash
adb -t <id> shell am start -n com.cosmicforge.logistics.customer/.MainActivity
adb -t <id> shell am start -n com.cosmicforge.logistics.taxiprovider/.MainActivity
```

`adb shell input text` drops spaces — use `%s` instead of a space.

## 2. What is already DONE and verified

### 2a. `total_trips` was never written (backend defect, fixed)

`taxi_providers.total_trips` was declared in the migration and read in two
repositories but **written by nothing in the service**, so every driver's
completed-trip count stayed at 0 forever.

Fixed in `services/driver-taxi-service/internal/features/booking/repositories/postgres_booking_repository.go`
→ `MarkCompleted`. The completion UPDATE is now a data-modifying CTE (`done`)
with a second CTE (`counted`) incrementing the counter. The completion
statement's own `status = in_progress` guard means it can succeed at most once
per booking, so the counter is exactly-once by construction; a replayed
completion is refused and does not inflate it. No surrounding transaction is
needed, which matters because `MarkCompleted` is called both with and without a
caller-supplied `Executor`.

### 2b. `rating` was never written (backend defect, fixed)

Same class of bug. Reviews accumulated in `booking_reviews` but
`taxi_providers.rating` was never recomputed. Dispatch already had this exact
fix; taxi never got it.

Fixed in `.../internal/features/booking/reviews/repository.go` → `Create`, now
wrapped in a transaction that recomputes the average. **Only
`customer_to_provider` counts** — the driver rating the passenger must never
move the driver's own score.

### 2c. Unearned 5.0-star ratings (fixed)

Consequence of 2b. The column defaults to `5.00` and both read paths
`COALESCE` a NULL to the same value, so an unrated driver was indistinguishable
from a flawless one. The passenger was shown "Moses A. · LAG123XY · **5.0 ★**"
for a driver nobody had ever rated.

- `GetAssignedDriver` now counts real `customer_to_provider` reviews.
- `AssignedDriver.RatingsCount` + `PublicDriverIdentity.RatingsCount`
  (`ratings_count` on the wire) added in `.../booking/models/driver.go`.
- **`Public()` sets `Rating` to nil when the count is zero.** Done server-side
  deliberately so every client stops making the claim, including ones not
  updated alongside.
- Customer app shows `4.5 ★ (12)` when earned, `New driver` when not.
  `ratingsCount` is **nullable** on the Dart side: null means an older server
  did not report it, and the count is then simply not rendered.

### 2d. Verification-code card redesign (the thing the user asked for)

`packages/ui_kit/lib/src/verification_code_card.dart`, rewritten.

The core error: the digits were rendered with `CosmicforgeLogisticsOtpInput`,
an **entry** widget. Six empty-looking outlined circles read as "type something
here", the opposite of what the screen is for.

Changes:
- Digits are now display tiles — large, tabular figures, tap-to-copy — and are
  the hero. QR demoted to 104px under an "or let them scan" divider.
- **Real defect found and fixed:** `_ExpiryLabel` computed the remaining time
  in `build()` with no timer behind it, so "Expires in 14m 05s" froze until
  something unrelated rebuilt the tree. The card is now a `StatefulWidget`
  driving its own 1-second tick, cancelled on dispose and when the deadline
  passes.
- Seconds are zero-padded — unpadded "14m 5s" → "14m 10s" makes the label
  jitter once a second.
- "Resend code" was a bare `TextButton` inheriting pale grey on a light card:
  an enabled action that looked disabled. States are now explicit.
- Uses `GestureDetector`, **not `InkWell`** — ink paints on the nearest
  ancestor `Material`, which sits behind the card's opaque background, so a
  ripple would never be visible.

**Public API is unchanged**, so all five call sites improve and none break
(taxi ×2, hauling, dispatch, truck_provider).

Page-level, in `apps/customer/.../taxi/ui/views/taxi_active_trip_view.dart`:
the code sat under 240px of decorative vehicle art, so you had to scroll to
find it — and once you had, the driver card telling you who you were handing it
to had scrolled off the top. While a code is outstanding (`awaitingHandover`)
the art now stands down and the code sits directly under the driver card, with
the ETA row moved below it.

### 2e. Regression I introduced earlier today, now fixed

Commit `e4899a0d` ("ask to keep running when the driver goes online") called
`Permission.ignoreBatteryOptimizations.request()` from the go-online tap. That
launches a system Activity. On this Honor handset it throws the driver clean
out of the app: logcat shows `appSwitch taxiprovider → launcher` with
`com.android.settings` started and frozen behind it, leaving them on their home
screen and **still offline**.

It was missed because the driver was already online from a previous run every
other time the screen was checked, so the go-online path was never exercised on
the new build.

It also bought nothing measurable: with the exemption granted by hand on the
same handset, the app was still demoted to `CACHED_EMPTY` when backgrounded and
the heartbeat still died — the OEM power manager overrides it.

Fixed in `apps/taxi_provider/lib/features/home/state/provider_home_controller.dart`
→ `_ensureBackgroundAllowance()`. It no longer calls `request()`; it only
checks `isGranted` and otherwise emits an informational notice. No forced
navigation.

**Design note for later:** the FCM tray notification added earlier today *did*
arrive while the app was frozen. FCM reaches a demoted process even when Dart
timers are dead, so push-driven presence refresh is a far more promising answer
to the Honor background problem than the battery exemption ever was.

## 3. Uncommitted files (nothing is committed yet)

Modified:
```
apps/customer/lib/features/taxi/models/taxi_models.dart
apps/customer/lib/features/taxi/ui/views/taxi_active_trip_view.dart
apps/taxi_provider/lib/features/home/state/provider_home_controller.dart
packages/ui_kit/lib/src/verification_code_card.dart
services/driver-taxi-service/internal/features/booking/models/driver.go
services/driver-taxi-service/internal/features/booking/repositories/postgres_booking_repository.go
services/driver-taxi-service/internal/features/booking/repositories/postgres_booking_repository_integration_test.go
services/driver-taxi-service/internal/features/booking/reviews/repository.go
services/driver-taxi-service/internal/features/booking/reviews/repository_integration_test.go
```

New:
```
packages/ui_kit/test/verification_code_card_test.dart
services/driver-taxi-service/internal/features/booking/models/driver_rating_test.go
```

Also untracked: `apps/taxi_provider/android/.kotlin/` — a Kotlin build artifact
directory, **not** part of this work. Do not commit it; consider gitignoring it.

Suggested commit split (one logical change each, no Claude co-author trailer):
1. taxi service: count completed trips and recompute driver rating
2. taxi service + customer app: do not show an unearned star rating
3. ui_kit + customer app: make the handover code readable
4. taxi driver app: do not throw the driver out of the app when going online

## 4. Test status (all measured, not assumed)

| Suite | Result |
|---|---|
| `driver-taxi-service` `go test -p 1 ./...` | **47 ok, 0 fail** (baseline at HEAD was 46 ok, 0 fail; +1 package because `booking/models` had no test file before) |
| `packages/ui_kit` | 9 new tests, all pass; full suite 18 pass |
| `apps/customer` | 192 pass / **5 fail** — verified byte-for-byte identical to a stashed baseline, all pre-existing |
| `apps/taxi_provider` | 42 pass, analyze clean |
| `apps/truck_provider` | 59 pass, analyze clean |
| `apps/dispatch_provider` | 84 pass, **0 errors** (202 pre-existing style infos, untouched files) |

The 5 pre-existing customer failures are:
```
customer_dark_mode_test.dart: all main tabs follow dark mode and preserve the session when switching
customer_home_design_test.dart: Home services remain usable at (Size(360.0, 640.0), 1.8)
customer_mock_flows_test.dart: Mock app has real tabs, prefilled booking and commerce navigation
widget_test.dart: completed saved customer profile opens home after me check
widget_test.dart: customer can complete Figma-style OTP and profile setup flow
```

**Correction to CLAUDE.md:** it warns of "~10 pre-existing taxi booking-repository
DB test failures". That does **not** reproduce on a fresh database — it is an
artifact of running against a pre-seeded one. On a clean DB the taxi suite is
fully green.

## 5. How to run the Go DB tests

A disposable Postgres 16 cluster, **not** the one on 5432:

```bash
export LC_ALL=C LANG=C
D=/private/tmp/claude-501/s/022980555463/scratchpad/pgtaxi
rm -rf "$D"; mkdir -p "$D"
initdb -D "$D" -U postgres
pg_ctl -D "$D" -o "-p 55433 -k $D -c listen_addresses=127.0.0.1" -l "$D/log" start
psql -h 127.0.0.1 -p 55433 -U postgres -c "create database taxi_test;"
```

**The taxi suite applies its own migrations and needs an EMPTY database.** Do
not pre-apply the migration files — several tests fail with
`relation "taxi_goods_provider_settings" already exists` if you do. Just point
the env var at a fresh empty DB:

```bash
cd services/driver-taxi-service
export TAXI_TEST_DATABASE_URL='postgres://postgres@127.0.0.1:55433/taxi_test?sslmode=disable'
go test -p 1 ./...
```

Use a brand-new database for each full run.

The cluster may still be running on port 55433 from this session; stop it with
`pg_ctl -D "$D" stop` when finished.

## 6. Staging state

**A deploy landed during this session.** The taxi container now runs
`ghcr.io/cosmicforgehealthnet/driver-taxi-service:9b33cdd93c80c685441da9c7c51e07175d73a535`
(started 08:50:09Z, healthy). Verified with
`git merge-base --is-ancestor a1ebd9c8 9b33cdd9` → **true**, so the image
contains today's earlier commits including the Comfort-availability fix
(`a1ebd9c8`) and the 120s/240s accept-window defaults (`d35ce921`).

Consequences:
- The Comfort fix is **now live and testable** — it was not when the booking
  test ran this morning.
- **`/opt/karrygo/taxi-service/taxi.env` lines 52–53 are now redundant** and
  should be removed:
  ```
  TAXI_BOOKING_MATCH_TIMEOUT=120
  TAXI_BOOKING_SEARCH_WINDOW=240
  ```
  They were added by hand this morning to get the 2-minute window live before
  the image carried it as a default. Backup: `taxi.env.bak-20261211075345`.
  After editing, apply with `deploy/platform/bin/apply-env.sh driver-taxi-service`
  (it recreates the container, because Docker copies env at creation).

The backend changes in section 2 are **NOT deployed** — they are uncommitted.

## 7. Full booking flow result from this session (for reference)

Booking `b190d474-70c5-451b-8344-7de6497d38a9`, Awoyaya → Ajah, Economy,
₦2,550. Ran end to end successfully:

- created 08:07:24Z → accepted 08:07:36Z → started 08:10:32Z → completed
  08:11:15Z → rated 08:12:38Z
- `status=completed`, `payment_status=paid`,
  `pickup_verification_status=verified`, `fare_final_kobo == fare_estimate_kobo`
- Ledger, balanced both times:
  - hold 08:07:36 — customer_available ₦2,550 → job_escrow ₦2,550
  - settlement 08:11:15 — job_escrow ₦2,550 → provider_payable ₦2,167.50 +
    platform_revenue ₦382.50 (platform fee exactly 15.0%)
- Fares reconcile exactly against the rate card: Economy ₦500 base + ₦100×13.9km
  + ₦20×33min = ₦2,550. Comfort ₦700 + ₦130×13.9 + ₦25×33 = ₦3,332.
- The FCM tray notification fired correctly with the copy from
  `requestNotificationText()`.
- **The 2-minute accept window was NOT actually exercised** — the offer was
  accepted 12s in by the stray `monkey` random tap described in section 1.

Test accounts: customer "Moses" (already signed in on the device). Driver
Moses Adeyemi `+2348112223344`, **economy** car LAG123XY — so book **Economy**.
Debug OTP is shown on-screen in these builds.

## 8. WHAT IS LEFT TO DO

### 8.1 Finish the driver APK build and install it (in progress)

A release build was running in `apps/taxi_provider` when this handoff was
written and had not produced an APK yet. Re-run if needed:

```bash
cd apps/taxi_provider && make build-apk          # points at staging already
adb -t <id> install -r build/app/outputs/flutter-apk/app-release.apk
```

The customer APK **is** built and **already installed** (built 12:44, installed).
Rebuild only if you change customer code:

```bash
cd apps/customer && make build-apk
```

### 8.2 Verify the go-online fix on device

Open the driver app, tap **Go online**, and confirm it now goes online instead
of bouncing to the launcher. This is the regression fix from 2e and is the
single most important thing to check.

### 8.3 Screenshot the redesigned code card (the user's actual request) — DONE

**Completed 2026-12-12.** Full live booking executed on staging:
Driver (Moses A., Silver Toyota Corolla LAG123XY) went online → customer
booked Awoyaya → Ajah Economy ₦2,663 → driver accepted → "Start driving" →
"I've arrived" → customer app shows the redesigned verification code card.

Screenshot saved: `docs/screenshots/taxi-customer-verification-code-card.png`

Confirmed: digits are large and readable (6 grey boxes, code 802484), countdown
ticks ("Expires in 14m 28s"), QR is secondary (below an "or let them scan"
divider), no scrolling needed to reach the code. Booking cancelled after
screenshot (ride cleaned up).

### 8.4 Verify the Comfort fix now that it is deployed

At the fare-selection step, Comfort should now render dimmed and unselectable
with "No drivers nearby right now", because the only online driver has an
Economy car. This was untestable this morning and is testable now.

### 8.5 Remove the redundant staging env override — DONE

**Completed 2026-12-12.** Removed `TAXI_BOOKING_MATCH_TIMEOUT=120` and
`TAXI_BOOKING_SEARCH_WINDOW=240` from `/opt/karrygo/taxi-service/taxi.env`
(lines 52–53). Container recreated via `apply-env.sh` and confirmed healthy.
The code defaults (120s / 240s from commit `d35ce921`) are now authoritative.

### 8.6 Commit

Only after the above. Four commits suggested in section 3. **No
`Co-Authored-By: Claude` trailer.**

## 9. Things deliberately NOT done

- **No page-level widget test for the `TaxiActiveTripView` reordering.** Its
  fixture needs a full controller and booking state; the card itself is covered
  by the ui_kit tests and the ordering is verified by screenshot. Build one if
  you want belt and braces.
- **The once-a-second countdown liveness is not directly asserted.**
  `tester.pump()` advances the fake timer clock but not `DateTime.now()`, so a
  value-change assertion cannot be deterministic. The tests cover the timer's
  lifecycle, dispose, the expired state, and the formatting instead.
- The `GOOGLE_MAPS_API_KEY` committed in `apps/customer/Makefile` still needs
  rotating in Google Cloud (pre-existing, flagged in an earlier session).
- The phone's Location was switched on via adb during testing and has not been
  switched back off.
