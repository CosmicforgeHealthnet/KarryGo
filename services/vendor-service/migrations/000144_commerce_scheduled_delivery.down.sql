DROP INDEX IF EXISTS commerce_vendor_orders_scheduled_idx;
ALTER TABLE commerce_vendor_orders DROP COLUMN IF EXISTS scheduled_for;
ALTER TABLE commerce_quote_approvals DROP COLUMN IF EXISTS scheduled_for;
