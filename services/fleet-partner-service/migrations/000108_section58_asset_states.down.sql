UPDATE fleet_partner_eligibility_policies SET status = 'ARCHIVED', archived_at = now()
    WHERE id = 'elp_default_asset_retirement' AND status = 'ACTIVE';
DROP TABLE IF EXISTS fleet_partner_asset_reservations;
DROP TRIGGER IF EXISTS trg_fleet_partner_asset_status_guard ON fleet_partner_assets;
DROP FUNCTION IF EXISTS fleet_partner_asset_status_guard();
UPDATE fleet_partner_assets SET operational_status = 'AVAILABLE' WHERE operational_status IN ('RESERVED','INSPECTION_DUE');
ALTER TABLE fleet_partner_assets DROP CONSTRAINT IF EXISTS fleet_partner_assets_operational_status_check;
ALTER TABLE fleet_partner_assets ADD CONSTRAINT fleet_partner_assets_operational_status_check
    CHECK (operational_status IN ('AVAILABLE','ASSIGNED','IN_USE','BLOCKED','UNDER_MAINTENANCE','OUT_OF_SERVICE'));
