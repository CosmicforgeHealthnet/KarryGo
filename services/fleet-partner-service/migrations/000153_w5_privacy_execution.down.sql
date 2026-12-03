-- Export jobs of the two W5 types may exist and are append-only history,
-- so the restored constraint is NOT VALID (enforced for new rows only).
DELETE FROM fleet_partner_role_permissions WHERE permission_code IN ('workforce.restricted_notes.read','workforce.restricted_notes.manage');
DELETE FROM fleet_partner_permissions WHERE code IN ('workforce.restricted_notes.read','workforce.restricted_notes.manage');
ALTER TABLE fleet_partner_export_jobs DROP CONSTRAINT IF EXISTS fleet_partner_export_jobs_export_type_check_w5;
ALTER TABLE fleet_partner_export_jobs ADD CONSTRAINT fleet_partner_export_jobs_export_type_check_v3
  CHECK (export_type IN ('ORDERS','SHIPMENTS','PROVIDERS_WORKFORCE','ASSETS_MAINTENANCE','WAREHOUSE_INVENTORY','COMPLIANCE_INCIDENTS','INVOICES_RECEIVABLES','FULFILMENT_ORDERS','SUPPORT_CASE_PROJECTIONS')) NOT VALID;
DROP TABLE IF EXISTS fleet_partner_workforce_restricted_notes;
DROP TABLE IF EXISTS fleet_partner_privacy_erasure_actions;
DROP INDEX IF EXISTS idx_fleet_privacy_requests_execution;
ALTER TABLE fleet_partner_privacy_requests
    DROP COLUMN IF EXISTS completion_source,
    DROP COLUMN IF EXISTS export_job_id,
    DROP COLUMN IF EXISTS execution_available_at,
    DROP COLUMN IF EXISTS execution_lease_expires_at,
    DROP COLUMN IF EXISTS execution_error,
    DROP COLUMN IF EXISTS execution_attempts,
    DROP COLUMN IF EXISTS execution_status;
