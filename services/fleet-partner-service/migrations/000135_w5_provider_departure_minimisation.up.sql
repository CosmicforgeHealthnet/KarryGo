-- W5 / spec 56: when a provider membership has ended and its retention
-- period allows, the organization-held personal fields of the departed
-- provider are minimised once; this column records when, so the sweep is
-- idempotent. The provider's platform identity is never touched.
ALTER TABLE fleet_partner_organization_provider_memberships
    ADD COLUMN IF NOT EXISTS personal_data_minimised_at timestamptz;
CREATE INDEX IF NOT EXISTS idx_fleet_memberships_departure_minimisation
    ON fleet_partner_organization_provider_memberships (removed_at)
    WHERE status = 'REMOVED' AND personal_data_minimised_at IS NULL;
