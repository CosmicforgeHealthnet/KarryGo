-- Section 58.1 (W2): organization REJECTED, RESTRICTED and CLOSURE_PENDING.
-- Additive: every existing status stays valid.
ALTER TABLE fleet_partner_organizations
    DROP CONSTRAINT IF EXISTS fleet_partner_organizations_status_check;

ALTER TABLE fleet_partner_organizations
    ADD CONSTRAINT fleet_partner_organizations_status_check
    CHECK (status IN (
        'DRAFT', 'PENDING_REVIEW', 'CONTACT_VERIFIED', 'BUSINESS_SUBMITTED', 'UNDER_REVIEW',
        'CHANGES_REQUIRED', 'REJECTED', 'ACTIVE', 'RESTRICTED', 'SUSPENDED', 'CLOSURE_PENDING',
        'CLOSED', 'ARCHIVED'
    ));
