-- A shop whose own rider has no app can mark its delivery done. That is the
-- shop's word, so the order waits for the customer: they confirm, or report
-- a problem, and with no answer it confirms itself after 24 hours. The
-- shop's money for the order is only released once it is confirmed.
CREATE TABLE IF NOT EXISTS commerce_shop_delivery_confirmations (
    vendor_order_id text PRIMARY KEY REFERENCES commerce_vendor_orders (id) ON DELETE RESTRICT,
    business_id     text NOT NULL,
    marked_by       text NOT NULL,
    marked_at       timestamptz NOT NULL DEFAULT now(),
    outcome         text NOT NULL DEFAULT 'WAITING'
        CHECK (outcome IN ('WAITING', 'CONFIRMED', 'AUTO_CONFIRMED', 'DISPUTED')),
    decided_at      timestamptz,
    customer_note   text NOT NULL DEFAULT '' CHECK (char_length(customer_note) <= 500)
);

CREATE INDEX IF NOT EXISTS commerce_shop_delivery_waiting_idx
    ON commerce_shop_delivery_confirmations (marked_at) WHERE outcome = 'WAITING';
CREATE INDEX IF NOT EXISTS commerce_shop_delivery_business_idx
    ON commerce_shop_delivery_confirmations (business_id, outcome);
