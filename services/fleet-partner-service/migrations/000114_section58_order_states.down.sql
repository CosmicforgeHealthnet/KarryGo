UPDATE fleet_partner_private_orders SET status = 'ASSIGNED' WHERE status = 'EXECUTION_REQUESTED';
ALTER TABLE fleet_partner_private_orders DROP CONSTRAINT IF EXISTS fleet_partner_private_orders_status_check;
ALTER TABLE fleet_partner_private_orders ADD CONSTRAINT fleet_partner_private_orders_status_check
    CHECK (status IN ('DRAFT','AWAITING_APPROVAL','CONFIRMED','PLANNED','ASSIGNED','IN_PROGRESS',
                      'COMPLETED','CANCELLED','FAILED','PARTIALLY_COMPLETED'));
