# Customer Home redesign

The redesign lives on `feature/customer-home-redesign`. Do not merge it into staging until the actual application has been reviewed against the approved design.

Home has a fixed personalized greeting, profile photo, saved-location shortcut, chat (when signed in), notifications and cart actions. Its body contains three rotating campaigns, search, Ride/Food/Groceries/Parcel/Truck shortcuts, active and recent orders, recommendations, reorder actions, saved places, nearby restaurants and grocery stores, a parcel promotion and wallet access. Existing recurring baskets and support remain reachable.

The 16 optimized WebP images from `karryam-home-assets.zip` are in `assets/home/`, which is registered in `pubspec.yaml`. Hero images have no baked-in text, so campaign copy remains readable and accessible. Campaigns rotate every six seconds, can be swiped, respect reduced motion and stop advancing when another route is open.

Live content uses the existing booking, commerce, saved-location and wallet APIs. Mock data is restricted to Mock mode. Do not invent prices, discounts, ratings, balances, orders or saved addresses to match the reference. An offer can display a discount only when a real eligible promotion exists.

## Review

- `test/customer_home_design_test.dart`: service destinations, fixed header, narrow phones, larger text, light/dark themes, carousel rotation, swipe and campaign actions.
- `test/customer_mock_flows_test.dart`: parsed orders/catalogues, booking and commerce flows, real app tab navigation, plus rendered home previews.
- `test/customer_home_states_test.dart`: empty, loading and offline recovery without fabricated content.
- `test/saved_place_home_action_test.dart`: saved-place actions.
- Previews are generated under `build/design-preview/`; they are actual Flutter renders rather than the reference mockup.

An installed-device review and Live backend verification must be reported separately from Mock/widget checks. Passing widget tests does not establish production readiness.

## Verified on 14 December 2026

- All 18 checks across home layout, home states, Mock flows, saved-place actions and app authentication/navigation passed.
- The complete Mock app navigation test also passed separately in dark mode.
- The complete home page passed at 360 px width and 180% text size; the service/header checks also cover 320 px at 130% text size.
- Actual light, dark and large-text Flutter renders were inspected in `build/design-preview/`.
- A debug browser preview build succeeded. The headless browser did not reach the home screen within the runtime check, so browser runtime acceptance is not counted as passed. This is not an Android installation or a Live backend acceptance test.
- Targeted static analysis did not finish; it is not counted as passed. The Flutter test compilation and the 18 automated checks above did finish successfully.
- The 16 image assets were pushed in commit `ba35bc05`. All redesign fixes remain on `feature/customer-home-redesign`; staging has not been merged or pushed.

- Android debug update installed on the connected TECNO KM7. The Live-mode debug switch no longer creates an Overlay/Tooltip error; a regression test covers its rendering. Live home showed the preserved David profile and recent order. Mock home rendered with local data; returning to Live restored the original account. No real orders or payments were made during this review.
- Live recommendations and regular baskets displayed load errors on the phone; those backend integrations are not accepted as passed. Staging remains unchanged.
