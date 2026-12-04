-- Restores the strict append-only rule and removes the X2 columns. Values
-- already sealed in place stay sealed (the application still opens them);
-- coordinates moved into location_sealed are lost on rollback, so run the
-- rollback only before any location has been sealed.
DROP TRIGGER IF EXISTS trg_fleet_proof_records_append_only ON fleet_partner_proof_records;
CREATE TRIGGER trg_fleet_proof_records_append_only BEFORE UPDATE OR DELETE ON fleet_partner_proof_records
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();
DROP FUNCTION IF EXISTS fleet_partner_proof_records_guard();
ALTER TABLE fleet_partner_proof_records DROP COLUMN IF EXISTS location_sealed;
ALTER TABLE fleet_partner_tracking_projections DROP COLUMN IF EXISTS location_sealed;
DROP INDEX IF EXISTS uq_fleet_partner_staff_invitation_pending_bidx;
ALTER TABLE fleet_partner_organization_staff_invitations DROP COLUMN IF EXISTS email_bidx;
DROP INDEX IF EXISTS idx_fleet_partner_identity_phone_bidx_all;
DROP INDEX IF EXISTS idx_fleet_partner_identity_email_bidx_all;
DROP INDEX IF EXISTS uq_fleet_partner_identity_phone_bidx;
DROP INDEX IF EXISTS uq_fleet_partner_identity_email_bidx;
ALTER TABLE fleet_partner_corporate_identities DROP COLUMN IF EXISTS phone_bidx, DROP COLUMN IF EXISTS email_bidx;
