-- A customer may ask for delivery at a later time instead of now. The time is
-- part of what they approved, and every vendor order cut from that approval
-- carries it. NULL means "as soon as possible", which is every existing row.
ALTER TABLE commerce_quote_approvals
    ADD COLUMN scheduled_for timestamptz;

ALTER TABLE commerce_vendor_orders
    ADD COLUMN scheduled_for timestamptz;

CREATE INDEX commerce_vendor_orders_scheduled_idx
    ON commerce_vendor_orders (business_id, scheduled_for)
    WHERE scheduled_for IS NOT NULL;
