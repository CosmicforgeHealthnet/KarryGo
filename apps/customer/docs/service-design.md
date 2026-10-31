# Grocery, parcel and truck redesign

Grocery discovery keeps location and search prominent. Shops use editorial
photography; inside a shop, a responsive product grid replaces oversized cards.
Product selection retains variants, pack sizes, quantities, measured goods and
replacement preferences. Cart, checkout and order thumbnails resolve actual
product IDs against the shop catalogue. Live customer discovery now includes
ordered product media from `shop_product_media`; no inventory quantities were
added to the public projection. Search generations prevent slower old results
from replacing newer category/search choices.

Parcel booking uses one pickup/destination panel, then a route preview, compact
package choices, receiver details and an itemised wallet review. Truck booking
has four steps: route, load, receiver, review. Existing truck types, load weights,
loaders and scheduling retain their wire values. Photography illustrates parcel
packing and loading a truck; it never represents an assigned provider. Searching
uses the route and progress instead of repeating a decorative vehicle card.
Success/error states remove duplicate slogans while retaining the actual service
message and available recovery actions.

Inter, Karryam colours, semantic destructive actions and light/dark styles are
shared with the rest of the app. Existing payment behaviour is preserved: parcel
fare is held before rider search; truck fare is held when a driver accepts.

## Generated assets and prompts

The built-in imagegen tool generated two source assets, copied into the app:
- `assets/food/grocery-photography.png`: a 2x2 photography atlas (tomatoes,
  wholegrain bread, orange juice, eggs), cropped at render time.
- `assets/services/delivery-photography.png`: a photographic diptych (parcel
  packing, truck loading), cropped at render time.

Grocery prompt: A single high-end grocery catalogue photography asset, precise
2x2 contact sheet, four square photographs with no gutters and no text or logos.
Top left: five fresh ripe tomatoes with a small green vine on warm off-white
tabletop. Top right: a sliced wholegrain bread loaf, appetising texture, on
matching tabletop. Bottom left: a plain transparent glass of fresh orange juice,
full glass in view, condensation. Bottom right: six brown eggs in an open small
plain paper carton, whole carton in view. Every subject centered safely inside
its quadrant with breathing room. Consistent natural soft daylight, real
photographic texture, refined editorial grocery product photography. No
illustrations, packaging branding, labels, type or graphic decorations.

Delivery prompt: One refined editorial photography diptych: two equal square
photographs side by side, no gap, no text, no logos. LEFT square: close-up natural
photograph of the hands of a Black Nigerian adult carefully sealing a small
clean cardboard parcel with plain brown tape on a warm off-white table, soft
daylight, restrained uncluttered composition; no visible face. RIGHT square: a
clean unbranded white compact box truck parked beside a Lagos apartment building,
with two Black adult movers safely carrying a closed cardboard box toward its
open rear, natural daylight, calm professional service, realistic proportions,
no readable signage or vehicle plates. Both subjects centered within their
separate square, quiet neutral palette, authentic photographic texture, premium
editorial mobile-app imagery. No illustrations, no graphics, no stylized 3D,
no slogans.

## Checks

The gallery covers the commerce, parcel and truck screens, scroll positions,
product-options and vehicle-choice sheets in both themes. Mock regression tests
cover category filtering, exact product media, and complete booking navigation.
Shop package tests cover public media projection and array ordering. Database
hydration assertions run when VENDOR_SERVICE_TEST_DATABASE_URL is configured;
otherwise integration tests explicitly skip. Backend changes are local and must
be deployed before an existing live shop catalogue can return the new field.
