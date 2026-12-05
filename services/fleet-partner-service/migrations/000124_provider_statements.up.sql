-- W3 / spec 57.6: provider_statements.
--
-- A stored monthly statement of a provider's company sub-wallet movements:
-- opening balance, completed allocations, deductions (approved deductions
-- and reversals), completed withdrawals and the closing balance. A closed
-- month's statement is written once and never changed; the current month's
-- is regenerated until the month closes. GET /providers/{id}/statements
-- reads these rows, generating any that are missing.
CREATE TABLE IF NOT EXISTS fleet_partner_provider_statements (
    id                text PRIMARY KEY,
    organization_id   text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    membership_id     text NOT NULL REFERENCES fleet_partner_organization_provider_memberships (id) ON DELETE RESTRICT,
    period            text NOT NULL CHECK (period ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
    currency          text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    opening_minor     bigint NOT NULL,
    allocations_minor bigint NOT NULL CHECK (allocations_minor >= 0),
    deductions_minor  bigint NOT NULL CHECK (deductions_minor >= 0),
    withdrawals_minor bigint NOT NULL CHECK (withdrawals_minor >= 0),
    closing_minor     bigint NOT NULL,
    period_closed     boolean NOT NULL DEFAULT false,
    generated_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (membership_id, period),
    CHECK (closing_minor = opening_minor + allocations_minor - deductions_minor - withdrawals_minor)
);
CREATE INDEX IF NOT EXISTS idx_fleet_provider_statements_org
    ON fleet_partner_provider_statements (organization_id, membership_id, period DESC);
