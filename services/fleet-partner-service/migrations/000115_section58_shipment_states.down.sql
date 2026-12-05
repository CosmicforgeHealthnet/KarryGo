-- Milestones fold back to their pre-58.6 meaning.
UPDATE fleet_partner_shipments SET status = 'ASSIGNED' WHERE status = 'MANIFESTED';
UPDATE fleet_partner_shipments SET status = 'IN_TRANSIT'
    WHERE status IN ('PICKED_UP','AT_HUB','OUT_FOR_DELIVERY','DELIVERY_FAILED','RETURNING','EXCEPTION');
UPDATE fleet_partner_shipments SET status = 'COMPLETED' WHERE status = 'DELIVERED';
UPDATE fleet_partner_shipments SET status = 'FAILED' WHERE status = 'RETURNED';
ALTER TABLE fleet_partner_shipments DROP CONSTRAINT IF EXISTS fleet_partner_shipments_status_check;
ALTER TABLE fleet_partner_shipments ADD CONSTRAINT fleet_partner_shipments_status_check
    CHECK (status IN ('DRAFT','READY','PLANNED','ASSIGNED','IN_TRANSIT','COMPLETED','FAILED',
                      'PARTIALLY_COMPLETED','CANCELLED'));
