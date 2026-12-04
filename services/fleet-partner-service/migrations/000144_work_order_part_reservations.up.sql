-- SECTION30-CLEANUP-RELEASE: one additive table; no rows are rewritten and no released column is dropped.
-- Spec 57.5 (X1): parts reserved for a work order. A reservation holds
-- quantity at one inventory location; the balance's quantity_reserved
-- (000120) is always the sum of the outstanding quantity of the live
-- reservations at that (location, part), changed in the same transaction as
-- the reservation row. Issuing moves reserved quantity to consumed (an ISSUE
-- stock movement against the work order); releasing returns it to free
-- stock. Completing or cancelling the work order releases what is left.
CREATE TABLE IF NOT EXISTS fleet_partner_work_order_part_reservations (
    id                    text PRIMARY KEY,
    organization_id       text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    work_order_id         text NOT NULL REFERENCES fleet_partner_work_orders (id) ON DELETE RESTRICT,
    part_id               text NOT NULL REFERENCES fleet_partner_parts (id) ON DELETE RESTRICT,
    inventory_location_id text NOT NULL REFERENCES fleet_partner_inventory_locations (id) ON DELETE RESTRICT,
    quantity_reserved     numeric(18,3) NOT NULL CHECK (quantity_reserved > 0),
    quantity_issued       numeric(18,3) NOT NULL DEFAULT 0 CHECK (quantity_issued >= 0),
    quantity_released     numeric(18,3) NOT NULL DEFAULT 0 CHECK (quantity_released >= 0),
    status                text NOT NULL DEFAULT 'RESERVED'
                          CHECK (status IN ('RESERVED','PARTIALLY_ISSUED','ISSUED','RELEASED')),
    created_by            text NOT NULL,
    version               bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_at            timestamptz NOT NULL DEFAULT now(),
    updated_at            timestamptz NOT NULL DEFAULT now(),
    CHECK (quantity_issued + quantity_released <= quantity_reserved),
    -- status always describes the quantities.
    CHECK (status = CASE
        WHEN quantity_issued + quantity_released < quantity_reserved AND quantity_issued = 0 THEN 'RESERVED'
        WHEN quantity_issued + quantity_released < quantity_reserved THEN 'PARTIALLY_ISSUED'
        WHEN quantity_issued > 0 THEN 'ISSUED'
        ELSE 'RELEASED' END)
);
CREATE INDEX IF NOT EXISTS idx_fleet_work_order_part_reservations_work_order
    ON fleet_partner_work_order_part_reservations (organization_id, work_order_id, created_at);
CREATE INDEX IF NOT EXISTS idx_fleet_work_order_part_reservations_live
    ON fleet_partner_work_order_part_reservations (inventory_location_id, part_id)
    WHERE status IN ('RESERVED','PARTIALLY_ISSUED');
