-- Section 58.6 (W2): shipment delivery milestones.
ALTER TABLE fleet_partner_shipments DROP CONSTRAINT IF EXISTS fleet_partner_shipments_status_check;
ALTER TABLE fleet_partner_shipments ADD CONSTRAINT fleet_partner_shipments_status_check
    CHECK (status IN ('DRAFT','READY','PLANNED','ASSIGNED','MANIFESTED','PICKED_UP','IN_TRANSIT','AT_HUB',
                      'OUT_FOR_DELIVERY','DELIVERED','DELIVERY_FAILED','RETURNING','RETURNED','EXCEPTION',
                      'COMPLETED','FAILED','PARTIALLY_COMPLETED','CANCELLED'));
