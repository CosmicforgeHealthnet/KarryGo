-- W5 / spec 57.7: idempotency records name the resource a command touched,
-- and replay bodies are sealed at rest with field encryption (application
-- side; legacy plaintext rows stay readable and are re-sealed by the
-- field-encryption backfill).
ALTER TABLE fleet_partner_idempotency_keys
    ADD COLUMN IF NOT EXISTS resource_type text,
    ADD COLUMN IF NOT EXISTS resource_id text;
CREATE INDEX IF NOT EXISTS idx_fleet_partner_idempotency_resource
    ON fleet_partner_idempotency_keys (organization_id, resource_type, resource_id)
    WHERE resource_id IS NOT NULL;
