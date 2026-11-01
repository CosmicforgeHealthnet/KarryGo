DROP TABLE IF EXISTS commerce_order_cart_item_snapshots;
DROP INDEX IF EXISTS commerce_carts_one_live_order_change_idx;
DELETE FROM commerce_carts WHERE purpose = 'ORDER_CHANGE';
DROP INDEX IF EXISTS commerce_carts_one_live_domain_idx;
CREATE UNIQUE INDEX commerce_carts_one_live_domain_idx
    ON commerce_carts(customer_id, domain)
    WHERE status IN ('ACTIVE', 'CHECKOUT_IN_PROGRESS');
ALTER TABLE commerce_carts
    DROP CONSTRAINT IF EXISTS commerce_carts_order_change_source_chk,
    DROP CONSTRAINT IF EXISTS commerce_carts_purpose_chk,
    DROP COLUMN IF EXISTS source_parent_order_id,
    DROP COLUMN IF EXISTS purpose;
