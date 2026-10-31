# Customer journeys

Booking UI shares a single Inter type scale, journey cards, fixed primary actions, custom SVG symbols, and semantic feedback colours. Pages scroll independently of their bottom action. Existing API models and booking controllers still own all mutations and statuses.

- Ride/parcel mode choice, address selection, vehicle fares, package/receiver details, truck details, wallet review, matching, active trips, ratings and terminal states use the new journey components.
- Address changes retain search/map selection and saved-place coordinates. Mock uses the same screens with its existing offline providers.
- Taxi fare reservation occurs on driver acceptance. Bike delivery reserves before matching. Truck reservation occurs on acceptance. The UI describes these distinctions rather than labelling every request as payment processing.
- Active delivery maps retain live tracking and handover-code controls. Taxi has no fabricated driver-location endpoint.
- Food/shop product cards, cart controls and checkout review use clearer hierarchy. Product options, quantities, coupons, address, delivery speed and quoted totals retain their existing API contracts.
- Saved places retain CRUD operations. Success notices appear only after successful mutations; errors preserve controller/API messages.

Validation: static analysis, responsive home checks, package editor validation at small/large text sizes, Mock API lifecycle checks, food/shop controller checkout, and real-screen Mock ride request through matching. These checks do not establish live production readiness or replace device review.
