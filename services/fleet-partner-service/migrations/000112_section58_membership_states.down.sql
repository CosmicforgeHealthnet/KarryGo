UPDATE fleet_partner_organization_provider_memberships SET status = 'ACTIVE' WHERE status = 'TEMPORARILY_UNAVAILABLE';
DROP INDEX IF EXISTS idx_fleet_partner_memberships_unavailable_until;
DROP INDEX IF EXISTS uq_fleet_partner_provider_live_category;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_partner_provider_live_category
    ON fleet_partner_organization_provider_memberships (provider_service, provider_id)
    WHERE provider_id IS NOT NULL
      AND status IN ('PENDING_PROVIDER_ACCEPTANCE','PENDING_SETUP','ACTIVE','SUSPENDED','ENDING');
ALTER TABLE fleet_partner_organization_provider_memberships
    DROP COLUMN IF EXISTS unavailable_set_by,
    DROP COLUMN IF EXISTS unavailable_until,
    DROP COLUMN IF EXISTS unavailable_reason;
ALTER TABLE fleet_partner_organization_provider_memberships
    DROP CONSTRAINT IF EXISTS fleet_partner_organization_provider_memberships_status_check;
ALTER TABLE fleet_partner_organization_provider_memberships
    ADD CONSTRAINT fleet_partner_organization_provider_memberships_status_check
    CHECK (status IN ('INVITED','PENDING_PROVIDER_ACCEPTANCE','PENDING_SETUP','ACTIVE',
                      'DECLINED','EXPIRED','CANCELLED','SUSPENDED','ENDING','REMOVED'));
