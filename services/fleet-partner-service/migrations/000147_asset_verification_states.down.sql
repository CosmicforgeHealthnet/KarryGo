-- Rollback folds unverified assets to OUT_OF_SERVICE (not usable, the
-- nearest earlier meaning: they must never become AVAILABLE without the
-- verification this migration introduced) and restores the 000108 guard.
ALTER TABLE fleet_partner_assets DISABLE TRIGGER trg_fleet_partner_asset_status_guard;
UPDATE fleet_partner_assets SET operational_status = 'OUT_OF_SERVICE', version = version + 1, updated_at = now()
    WHERE operational_status IN ('DRAFT','PENDING_VERIFICATION');
ALTER TABLE fleet_partner_assets ENABLE TRIGGER trg_fleet_partner_asset_status_guard;

DROP INDEX IF EXISTS idx_fleet_partner_assets_pending_verification;
ALTER TABLE fleet_partner_assets
    DROP COLUMN IF EXISTS verification_rejection_reason,
    DROP COLUMN IF EXISTS verified_at,
    DROP COLUMN IF EXISTS verified_by,
    DROP COLUMN IF EXISTS verification_submitted_at,
    DROP COLUMN IF EXISTS verification_submitted_by;

ALTER TABLE fleet_partner_assets DROP CONSTRAINT IF EXISTS fleet_partner_assets_operational_status_check;
ALTER TABLE fleet_partner_assets ADD CONSTRAINT fleet_partner_assets_operational_status_check
    CHECK (operational_status IN ('AVAILABLE','RESERVED','ASSIGNED','IN_USE','INSPECTION_DUE','BLOCKED',
                                  'UNDER_MAINTENANCE','OUT_OF_SERVICE'));

CREATE OR REPLACE FUNCTION fleet_partner_asset_status_guard() RETURNS trigger AS $$
DECLARE
    allowed text[];
BEGIN
    IF NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status THEN
        IF NOT ((OLD.lifecycle_status = 'ACTIVE' AND NEW.lifecycle_status IN ('RETIRED','ARCHIVED'))
             OR (OLD.lifecycle_status = 'RETIRED' AND NEW.lifecycle_status = 'ARCHIVED')) THEN
            RAISE EXCEPTION 'asset lifecycle transition % -> % is not allowed', OLD.lifecycle_status, NEW.lifecycle_status
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;
    IF NEW.operational_status IS DISTINCT FROM OLD.operational_status THEN
        IF OLD.lifecycle_status <> 'ACTIVE' OR NEW.lifecycle_status <> 'ACTIVE' THEN
            RAISE EXCEPTION 'asset % is % and cannot change operational status', OLD.id, OLD.lifecycle_status
                USING ERRCODE = 'check_violation';
        END IF;
        allowed := CASE OLD.operational_status
            WHEN 'AVAILABLE' THEN ARRAY['RESERVED','ASSIGNED','IN_USE','INSPECTION_DUE','BLOCKED','UNDER_MAINTENANCE','OUT_OF_SERVICE']
            WHEN 'RESERVED' THEN ARRAY['AVAILABLE','ASSIGNED','INSPECTION_DUE','BLOCKED','UNDER_MAINTENANCE','OUT_OF_SERVICE']
            WHEN 'ASSIGNED' THEN ARRAY['AVAILABLE','IN_USE','INSPECTION_DUE','BLOCKED','UNDER_MAINTENANCE','OUT_OF_SERVICE']
            WHEN 'IN_USE' THEN ARRAY['AVAILABLE','ASSIGNED','INSPECTION_DUE','BLOCKED','OUT_OF_SERVICE']
            WHEN 'INSPECTION_DUE' THEN ARRAY['AVAILABLE','ASSIGNED','BLOCKED','UNDER_MAINTENANCE','OUT_OF_SERVICE']
            WHEN 'BLOCKED' THEN ARRAY['AVAILABLE','ASSIGNED','UNDER_MAINTENANCE']
            WHEN 'UNDER_MAINTENANCE' THEN ARRAY['AVAILABLE','ASSIGNED','BLOCKED','OUT_OF_SERVICE']
            WHEN 'OUT_OF_SERVICE' THEN ARRAY['AVAILABLE','ASSIGNED','BLOCKED','UNDER_MAINTENANCE']
            ELSE ARRAY[]::text[] END;
        IF NOT (NEW.operational_status = ANY (allowed)) THEN
            RAISE EXCEPTION 'asset operational transition % -> % is not allowed', OLD.operational_status, NEW.operational_status
                USING ERRCODE = 'check_violation';
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
