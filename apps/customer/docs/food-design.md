# Food journey design

Restaurant discovery uses editorial photographs and short, factual metadata.
Menus use split rows: name, optional description and price opposite the food
photo. Meals and drinks have separate mock menu sections. Product choices retain
backend variants, modifier constraints and quantity validation. The cart uses
compact photo rows, quantity controls, delivery details and an estimate. Checkout
uses a receipt layout and the approved quote total. Orders and tracking reuse
catalogue photos by item identity; current catalogue availability never changes
historical order names or prices.

The existing server cart `item_ref` is now parsed by the customer model. Cart
and order thumbnails resolve that ID against the branch catalogue, with one
cached catalogue request per branch. A missing or failed image uses a neutral
placeholder, not an unrelated food picture. Catalogue APIs retain their current
50-item response limit; older or unpublished items may therefore have no photo.
No API contract or payment sequence was changed. Mock drinks and prices follow
the same catalogue contract used by the live client.

## Photography

Built-in imagegen produced `assets/food/menu-photography.png`, one four-quadrant
catalogue sheet. Flutter clips its jollof, chicken, water and juice quadrants
without altering the original file. This asset is for mock catalogue content;
live catalogue photos come from each restaurant's media references.

Prompt: Create a single polished food catalogue photography contact sheet, a
precise 2 by 2 grid with four equally sized square photographs, no gutters, no
text, no labels, no logos. Top left: Nigerian smoky jollof rice with grilled
chicken and plantain on a cream ceramic plate. Top right: grilled chicken wings
on a small cream plate with a tiny pot of pepper sauce. Bottom left: a clear
chilled unbranded sealed bottle of still water, full bottle visible. Bottom right:
a clear glass of fresh orange juice with condensation, full glass visible. Each
square has its own clean warm off-white tabletop background, natural soft window
light, realistic appetising editorial food photography, subtle natural shadows.
Exactly four separate product photographs aligned to the four quadrants, all
objects safely within their quadrant. Intended as source photography for a
Nigerian food ordering app.

## Verification

The palette gallery can render commerce routes with
`--dart-define=CUSTOMER_AUDIT_FOOD_ONLY=true`, adding
`--dart-define=CUSTOMER_AUDIT_LIGHT=true` for light mode. Previews are written to
`build/design-preview/food-light/` and `build/design-preview/audit/`.
Mock flow tests cover distinct food/drink media, cart item identity, catalogue
photo lookup and the existing cart-to-paid-order transition.
