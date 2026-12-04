-- The generated column holds no information status does not; dropping it
-- loses nothing (the API derives specStatus again).
DROP INDEX IF EXISTS idx_fleet_partner_private_orders_spec_status;
ALTER TABLE fleet_partner_private_orders DROP COLUMN IF EXISTS spec_status;
