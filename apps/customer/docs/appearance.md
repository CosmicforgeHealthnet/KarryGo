# Customer appearance

Profile > Appearance offers Device, Light and Dark. The preference is private to
this installation, persisted with the existing secure-storage dependency and
retained across sign-out. Device mode follows platform brightness changes.

`core/customer_appearance.dart` owns selection and persistence. The app keeps one
MaterialApp and Navigator when the theme changes, preserving active flows.
`core/cosmicforge_logistics_app_theme.dart` defines the Material themes and Inter.

Existing screens retain their light palette. At widget boundaries,
`shared/design/customer_colors.dart` adapts those colours using explicit roles:
surface, brandSurface, foreground, border, filled-button text and shadow. Shared text styles
use `customerTextStyle`. New screens should prefer Theme.of(context).colorScheme
rather than introducing more fixed colours. Do not adapt already themed colours.

Filled brand buttons keep navy text; outlined actions use theme-aware foregrounds.
Errors retain red, warnings amber and success green. Photos, brand raster assets,
custom illustrative drawings and payment-provider web content are not inverted.
Native maps and the local Mock route map have dedicated dark rendering.

Checks:
- `flutter test --no-pub test/customer_dark_mode_test.dart`
- `flutter test --no-pub --dart-define=CUSTOMER_TEST_DARK=true test/customer_mock_flows_test.dart`

Real-device review is needed for platform map views, external checkout content,
keyboard/system bars and photographs in each onboarding slide.

## Palette audit coverage

The rendered gallery in `test/customer_booking_palette_audit_test.dart` covers
ride, parcel and truck booking views, search/active/completed/cancelled/error
states, wallet funding and withdrawal, transactions/disputes, profile editing,
saved locations, emergency contacts, support, food/shop carts, checkout, orders
and tracking. It includes the food-options sheet, contact form, support-chat
composer, shared location/cart/confirmation sheets, saved-place empty/error and
wallet-error states. Scrollable screens are inspected at the top, middle and end.
The current gallery produces 144 screen/state contrast samples.

`test/customer_dark_mode_test.dart` checks all five app tabs, including scroll
positions, persistence and changing theme without losing the authenticated
session. Onboarding/profile-setup and mock-flow tests also run with
`--dart-define=CUSTOMER_TEST_DARK=true`.

Screenshots and contrast reports are generated under `build/design-preview/`.
The contrast helper checks enabled Text widgets against their nearest opaque
surface and fails the gallery on detected mismatches. It does not measure text
inside raster imagery, native platform views or every possible dynamic response.
Those still require device review; automated coverage is not a claim that every
possible user state has been visually verified.

Brand panels use `CustomerColorRole.brandSurface`: light mode keeps the original
fill; dark mode uses deep Karryam teal (#123C38) with light foregrounds. Home
destination/saved-place panels and the wallet balance use this role. Neutral
canvas/cards remain charcoal. Saturated teal fills stay teal, pale teal accents
retain a teal tint, and success surfaces stay green rather than becoming grey.
