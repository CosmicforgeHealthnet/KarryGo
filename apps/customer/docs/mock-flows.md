# Customer Mock flows

Debug Mock mode opens the actual four-tab Customer app after account setup. Release builds use Live only. The shared in-memory backend is injected into existing API clients; it never falls back to network access. Mock accounts, wallet balances and bookings are separate from Live and reset when the app is recreated.

## How to try it

Finish setup, then choose **Go to home**. Home, Trips, Alerts and Profile use their real screens. The small flask button opens Mock controls on any screen: empty lists, no availability, low wallet balance, one failed request by service, trip/order advancement, an unavailable order item, replay onboarding, and Live switching. Wrong sign-in or handover codes fail; use `123456` to succeed. Payment checkout offers success, decline and cancel without an external payment page.

## Implemented paths

- Sign-in, verification, name setup, optional photo, profile editing and logout.
- Taxi passenger/parcel, bike delivery and truck bookings: editable defaults, place search, fare/availability, wallet, searching, assigned driver, pickup, trip progress, handover code, cancellation, completion, review and trip history.
- Food/shop discovery, catalogue, search, product selection, cart quantity/removal, delivery address/receiver, checkout validation, fulfilment planning, quote approval, wallet payment, orders, tracking, cancellation, support cases, replacement decisions and commercial change responses.
- Wallet summary, transactions, top-up success/decline/cancel, support disputes.
- Saved-place create/edit/delete, emergency contacts, support cases/chat with local replies, notification feed and empty/error states.
- Offline map and Places adapters, local profile-photo upload simulation. No real calls or payment requests are placed by Mock.

## Contracts checked

Client contracts are in `features/*/data` and `features/*/models`. Backend references include customer-service profile routes and saved-location DTOs; driver-taxi booking routes and statuses; driver-hauling booking routes; driver-dispatch booking customer handlers; vendor-service commerce OpenAPI contracts for discovery, carts, checkout, support cases, substitutions and commercial changes.

Customer withdrawal predates this work and is UI-only: the wallet service does not expose customer withdrawal/bank-account APIs. This must not be represented as a verified Live integration. Native permission denial can still be exercised through device settings in Live; Mock uses deterministic local location/photo outcomes.

## Verification

Focused tests exercise the real API parsers/controllers, food/shop checkout, retry and empty states, saved places, support, wallet idempotency, booking progression/handover/cancellation, and actual app tab navigation. Responsive home tests cover 360x640, 430x932, and larger text. These are local Mock checks, not deployed Live certification.
