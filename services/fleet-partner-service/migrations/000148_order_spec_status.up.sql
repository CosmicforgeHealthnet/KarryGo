-- SECTION30-CLEANUP-RELEASE: one additive generated column and one index; no stored status is rewritten and no released column is dropped.
-- Section 58.5 (X1): the Section 58.5 order state (SUBMITTED,
-- READY_FOR_DISPATCH, IN_EXECUTION and the shared names) is stored on every
-- order. It is a STORED generated column over status, so every existing row
-- is backfilled by this migration, every write keeps it in step in the same
-- statement, and it can never disagree with status. The mapping is the one
-- the API already returned as specStatus (orders/models.SpecStatus, ADR-016).
ALTER TABLE fleet_partner_private_orders
    ADD COLUMN IF NOT EXISTS spec_status text GENERATED ALWAYS AS (
        CASE status
            WHEN 'AWAITING_APPROVAL' THEN 'SUBMITTED'
            WHEN 'CONFIRMED' THEN 'READY_FOR_DISPATCH'
            WHEN 'PLANNED' THEN 'READY_FOR_DISPATCH'
            WHEN 'IN_PROGRESS' THEN 'IN_EXECUTION'
            ELSE status
        END) STORED;

CREATE INDEX IF NOT EXISTS idx_fleet_partner_private_orders_spec_status
    ON fleet_partner_private_orders (organization_id, spec_status, created_at DESC);
