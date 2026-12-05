-- Rows in the Section 58.1 states fall back to their nearest pre-58 meaning
-- so the narrower constraint can be restored. Status history is untouched.
UPDATE fleet_partner_organizations SET status = 'CHANGES_REQUIRED' WHERE status = 'REJECTED';
UPDATE fleet_partner_organizations SET status = 'ACTIVE' WHERE status IN ('RESTRICTED', 'CLOSURE_PENDING');

ALTER TABLE fleet_partner_organizations
    DROP CONSTRAINT IF EXISTS fleet_partner_organizations_status_check;

ALTER TABLE fleet_partner_organizations
    ADD CONSTRAINT fleet_partner_organizations_status_check
    CHECK (status IN (
        'DRAFT', 'PENDING_REVIEW', 'CONTACT_VERIFIED', 'BUSINESS_SUBMITTED', 'UNDER_REVIEW',
        'CHANGES_REQUIRED', 'ACTIVE', 'SUSPENDED', 'CLOSED', 'ARCHIVED'
    ));
