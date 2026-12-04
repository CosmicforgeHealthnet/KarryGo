DROP INDEX IF EXISTS idx_fleet_partner_audit_denied;
ALTER TABLE fleet_partner_audit_records DROP CONSTRAINT IF EXISTS fleet_partner_audit_records_outcome_check;
ALTER TABLE fleet_partner_audit_records
    DROP COLUMN IF EXISTS ua_hash,
    DROP COLUMN IF EXISTS ip_hash,
    DROP COLUMN IF EXISTS outcome;
