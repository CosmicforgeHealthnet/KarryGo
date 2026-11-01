-- Customer commercial changes started from a placed order.
--
-- An ORDER_CHANGE cart is rebuilt from the order's own line evidence so the
-- customer never has to empty or rebuild their shopping cart. It sits outside
-- the one-live-cart-per-domain rule, and checkout validates it without
-- reserving stock again: the order keeps the reservation it already holds.

ALTER TABLE commerce_carts
    ADD COLUMN purpose TEXT NOT NULL DEFAULT 'SHOPPING',
    ADD COLUMN source_parent_order_id TEXT,
    ADD CONSTRAINT commerce_carts_purpose_chk
        CHECK (purpose IN ('SHOPPING', 'ORDER_CHANGE')),
    ADD CONSTRAINT commerce_carts_order_change_source_chk
        CHECK ((purpose = 'ORDER_CHANGE') = (source_parent_order_id IS NOT NULL));

DROP INDEX commerce_carts_one_live_domain_idx;
CREATE UNIQUE INDEX commerce_carts_one_live_domain_idx
    ON commerce_carts(customer_id, domain)
    WHERE status IN ('ACTIVE', 'CHECKOUT_IN_PROGRESS') AND purpose = 'SHOPPING';

CREATE UNIQUE INDEX commerce_carts_one_live_order_change_idx
    ON commerce_carts(customer_id, source_parent_order_id)
    WHERE status IN ('ACTIVE', 'CHECKOUT_IN_PROGRESS') AND purpose = 'ORDER_CHANGE';

-- The cart line and its Food options as they stood when the order was cut.
-- Shopping carts are freely edited afterwards, so this is the only durable
-- source for rebuilding a placed order's lines (including modifiers).
CREATE TABLE commerce_order_cart_item_snapshots (
    order_line_id   TEXT PRIMARY KEY REFERENCES commerce_vendor_order_lines(id) ON DELETE CASCADE,
    parent_order_id TEXT NOT NULL,
    cart_item_id    TEXT NOT NULL,
    item            JSONB NOT NULL CHECK (jsonb_typeof(item) = 'object'),
    options         JSONB NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(options) = 'array'),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX commerce_order_cart_item_snapshots_parent_idx
    ON commerce_order_cart_item_snapshots(parent_order_id);
