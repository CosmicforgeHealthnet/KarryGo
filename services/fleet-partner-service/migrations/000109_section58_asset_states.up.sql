-- SECTION30-CLEANUP-RELEASE: CHECK widening and additive tables/columns only; the only UPDATE re-activates the platform-default approval policy row this migration inserts (if a rollback archived it). No rows are deleted and no released column is dropped.
-- Section 58.7 (W2): asset RESERVED and INSPECTION_DUE states, time-bounded
-- reservations, a database guard that enforces the asset transition matrix
-- on every write, and the platform-default approval policy for retirement.

ALTER TABLE fleet_partner_assets DROP CONSTRAINT IF EXISTS fleet_partner_assets_operational_status_check;
ALTER TABLE fleet_partner_assets ADD CONSTRAINT fleet_partner_assets_operational_status_check
    CHECK (operational_status IN ('AVAILABLE','RESERVED','ASSIGNED','IN_USE','INSPECTION_DUE','BLOCKED',
                                  'UNDER_MAINTENANCE','OUT_OF_SERVICE'));

-- The matrix mirrors models.CanTransitionOperational / CanTransitionLifecycle.
-- A retired or archived asset never changes operational status again.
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

DROP TRIGGER IF EXISTS trg_fleet_partner_asset_status_guard ON fleet_partner_assets;
CREATE TRIGGER trg_fleet_partner_asset_status_guard
    BEFORE UPDATE OF operational_status, lifecycle_status ON fleet_partner_assets
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_asset_status_guard();

CREATE TABLE IF NOT EXISTS fleet_partner_asset_reservations (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    asset_id        text NOT NULL REFERENCES fleet_partner_assets (id) ON DELETE RESTRICT,
    reserved_from   timestamptz NOT NULL,
    reserved_to     timestamptz NOT NULL,
    purpose         text NOT NULL CHECK (length(btrim(purpose)) > 0),
    status          text NOT NULL DEFAULT 'SCHEDULED'
                    CHECK (status IN ('SCHEDULED','ACTIVE','CONSUMED','EXPIRED','RELEASED')),
    created_by      text NOT NULL,
    version         bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    CHECK (reserved_to > reserved_from)
);
CREATE INDEX IF NOT EXISTS idx_fleet_partner_asset_reservations_live
    ON fleet_partner_asset_reservations (organization_id, asset_id, reserved_from)
    WHERE status IN ('SCHEDULED','ACTIVE');
CREATE INDEX IF NOT EXISTS idx_fleet_partner_asset_reservations_due
    ON fleet_partner_asset_reservations (status, reserved_from, reserved_to)
    WHERE status IN ('SCHEDULED','ACTIVE');

-- Retirement requires one approval from an owner or admin; never the
-- requester (Section 58.7).
INSERT INTO fleet_partner_eligibility_policies
    (id, organization_id, policy_key, operation_type, version, approval_required, minimum_approvals,
     eligible_role_ids, self_approval_allowed, separation_of_duties, approval_ttl_seconds)
VALUES ('elp_default_asset_retirement', NULL, 'ASSET_RETIREMENT', 'ASSET_RETIREMENT', 1, true, 1,
        '["rol_system_owner","rol_system_admin"]'::jsonb, false, true, 604800)
ON CONFLICT (id) DO NOTHING;
UPDATE fleet_partner_eligibility_policies SET status = 'ACTIVE', archived_at = NULL
    WHERE id = 'elp_default_asset_retirement' AND status = 'ARCHIVED';
