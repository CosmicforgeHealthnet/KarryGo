-- Section 58.2 (W2): membership TEMPORARILY_UNAVAILABLE with reason and
-- optional end time. The membership stays live, so the one-live-membership
-- index covers it too.
ALTER TABLE fleet_partner_organization_provider_memberships
    DROP CONSTRAINT IF EXISTS fleet_partner_organization_provider_memberships_status_check;
ALTER TABLE fleet_partner_organization_provider_memberships
    ADD CONSTRAINT fleet_partner_organization_provider_memberships_status_check
    CHECK (status IN ('INVITED','PENDING_PROVIDER_ACCEPTANCE','PENDING_SETUP','ACTIVE','TEMPORARILY_UNAVAILABLE',
                      'DECLINED','EXPIRED','CANCELLED','SUSPENDED','ENDING','REMOVED'));

ALTER TABLE fleet_partner_organization_provider_memberships
    ADD COLUMN IF NOT EXISTS unavailable_reason text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS unavailable_until timestamptz,
    ADD COLUMN IF NOT EXISTS unavailable_set_by text NOT NULL DEFAULT '';

DROP INDEX IF EXISTS uq_fleet_partner_provider_live_category;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_partner_provider_live_category
    ON fleet_partner_organization_provider_memberships (provider_service, provider_id)
    WHERE provider_id IS NOT NULL
      AND status IN ('PENDING_PROVIDER_ACCEPTANCE','PENDING_SETUP','ACTIVE','TEMPORARILY_UNAVAILABLE','SUSPENDED','ENDING');

CREATE INDEX IF NOT EXISTS idx_fleet_partner_memberships_unavailable_until
    ON fleet_partner_organization_provider_memberships (unavailable_until)
    WHERE status = 'TEMPORARILY_UNAVAILABLE' AND unavailable_until IS NOT NULL;
