-- SECTION30-CLEANUP-RELEASE: CHECK widening, a replaced guard function and additive nullable columns only; no rows are rewritten or deleted and no released column is dropped.
-- Section 58.7 (X1): asset DRAFT and PENDING_VERIFICATION. An asset may be
-- registered as a draft, submitted for verification and then verified
-- (-> AVAILABLE) or sent back to DRAFT for remediation. Unverified assets
-- never enter operation: the guard below only lets them move along the
-- verification edges, and a safety block leaves their status unchanged.

ALTER TABLE fleet_partner_assets DROP CONSTRAINT IF EXISTS fleet_partner_assets_operational_status_check;
ALTER TABLE fleet_partner_assets ADD CONSTRAINT fleet_partner_assets_operational_status_check
    CHECK (operational_status IN ('DRAFT','PENDING_VERIFICATION','AVAILABLE','RESERVED','ASSIGNED','IN_USE',
                                  'INSPECTION_DUE','BLOCKED','UNDER_MAINTENANCE','OUT_OF_SERVICE'));

ALTER TABLE fleet_partner_assets
    ADD COLUMN IF NOT EXISTS verification_submitted_by text,
    ADD COLUMN IF NOT EXISTS verification_submitted_at timestamptz,
    ADD COLUMN IF NOT EXISTS verified_by text,
    ADD COLUMN IF NOT EXISTS verified_at timestamptz,
    ADD COLUMN IF NOT EXISTS verification_rejection_reason text;

CREATE INDEX IF NOT EXISTS idx_fleet_partner_assets_pending_verification
    ON fleet_partner_assets (organization_id, verification_submitted_at)
    WHERE operational_status = 'PENDING_VERIFICATION';

-- The matrix mirrors models.CanTransitionOperational / CanTransitionLifecycle.
-- DRAFT -> PENDING_VERIFICATION (submit); PENDING_VERIFICATION -> AVAILABLE
-- (verify) | DRAFT (reject). No operational state leads back into DRAFT or
-- PENDING_VERIFICATION. A retired or archived asset never changes
-- operational status again.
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
            WHEN 'DRAFT' THEN ARRAY['PENDING_VERIFICATION']
            WHEN 'PENDING_VERIFICATION' THEN ARRAY['AVAILABLE','DRAFT']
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
