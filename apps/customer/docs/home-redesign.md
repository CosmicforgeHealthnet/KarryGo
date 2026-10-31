# Customer Home redesign

Home uses a fixed viewport header with the Karryam mark, wordmark, notifications and account actions. Its content scrolls beneath that header. Inter uses the same regular/bold assets as Vendor. Customer has a dedicated SVG symbol family in `shared/design/customer_icons.dart` rather than Vendor icons or mixed platform glyphs.

The composition is a photographic ride feature, four equal-height service choices, saved places, the actual wallet balance, a parcel handoff story and activity access. Personal content comes from the existing saved-location and wallet APIs; failures have recovery and no balance or address is fabricated in Live.

Home routes keep their real booking/commerce controllers. The redesign extends to the car mode-selection page, booking page headers, plain back buttons, food/shop discovery heading and storefront cards, shared sheet/button themes, service route symbols and confirmation/error artwork. The broader account and activity information architecture remains separate from the Home composition.

Responsive checks cover small/tall phones and larger text, service callbacks, and fixed-header placement after scrolling. Real-app Mock navigation and commerce lifecycle checks remain in `customer_mock_flows_test.dart`. Rendered previews: `build/design-preview/customer-home-top.png` and `customer-home.png` (scrolled).
