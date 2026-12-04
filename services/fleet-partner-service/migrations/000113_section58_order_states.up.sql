-- Section 58.5 (W2): private order EXECUTION_REQUESTED.
ALTER TABLE fleet_partner_private_orders DROP CONSTRAINT IF EXISTS fleet_partner_private_orders_status_check;
ALTER TABLE fleet_partner_private_orders ADD CONSTRAINT fleet_partner_private_orders_status_check
    CHECK (status IN ('DRAFT','AWAITING_APPROVAL','CONFIRMED','PLANNED','ASSIGNED','EXECUTION_REQUESTED',
                      'IN_PROGRESS','COMPLETED','CANCELLED','FAILED','PARTIALLY_COMPLETED'));
