-- When the rider's app last checked in. Checkout counts a rider who is
-- switched on as free only while this is recent, so a rider who forgot to
-- switch off does not keep taking orders for the shop.
ALTER TABLE commerce_vendor_rider_availability
    ADD COLUMN IF NOT EXISTS last_seen_at timestamptz NOT NULL DEFAULT now();
