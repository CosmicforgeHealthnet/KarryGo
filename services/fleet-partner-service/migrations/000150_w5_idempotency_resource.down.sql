DROP INDEX IF EXISTS idx_fleet_partner_idempotency_resource;
ALTER TABLE fleet_partner_idempotency_keys
    DROP COLUMN IF EXISTS resource_id,
    DROP COLUMN IF EXISTS resource_type;
