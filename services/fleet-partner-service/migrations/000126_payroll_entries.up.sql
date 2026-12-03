-- W3 / spec 57.6: payroll_entries.
--
-- One row per provider per payroll period: the gross, deductions and net of
-- that provider's compensation items at the period's current calculation.
-- Payroll calculation writes it; approval, posting and reversal move its
-- status; posting links the allocation (financial posting operation) that
-- paid it.
CREATE TABLE IF NOT EXISTS fleet_partner_payroll_entries (
    id                    text PRIMARY KEY,
    organization_id       text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    payroll_period_id     text NOT NULL REFERENCES fleet_partner_payroll_periods (id) ON DELETE RESTRICT,
    membership_id         text NOT NULL REFERENCES fleet_partner_organization_provider_memberships (id) ON DELETE RESTRICT,
    currency              text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    calculation_version   bigint NOT NULL CHECK (calculation_version >= 1),
    gross_minor           bigint NOT NULL CHECK (gross_minor >= 0),
    deduction_minor       bigint NOT NULL CHECK (deduction_minor >= 0),
    net_minor             bigint NOT NULL,
    breakdown             jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(breakdown) = 'array'),
    status                text NOT NULL DEFAULT 'CALCULATED' CHECK (status IN ('CALCULATED', 'APPROVED', 'POSTED', 'REVERSED')),
    allocation_command_id text,
    version               bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_at            timestamptz NOT NULL DEFAULT now(),
    updated_at            timestamptz NOT NULL DEFAULT now(),
    UNIQUE (payroll_period_id, membership_id),
    CHECK (net_minor = gross_minor - deduction_minor)
);
CREATE INDEX IF NOT EXISTS idx_fleet_payroll_entries_membership
    ON fleet_partner_payroll_entries (organization_id, membership_id, payroll_period_id);

-- Periods calculated before this table existed get their entries from the
-- items of their current calculation.
INSERT INTO fleet_partner_payroll_entries
    (id, organization_id, payroll_period_id, membership_id, currency, calculation_version,
     gross_minor, deduction_minor, net_minor, breakdown, status)
SELECT 'pye_' || md5(i.payroll_period_id || ':' || i.membership_id), i.organization_id, i.payroll_period_id, i.membership_id,
       p.currency, p.calculation_version,
       COALESCE(sum(i.amount_minor) FILTER (WHERE i.amount_minor > 0), 0),
       COALESCE(-sum(i.amount_minor) FILTER (WHERE i.amount_minor < 0), 0),
       sum(i.amount_minor),
       jsonb_agg(jsonb_build_object('itemId', i.id, 'sourceType', i.source_type, 'reasonCode', i.reason_code, 'amountMinor', i.amount_minor) ORDER BY i.id),
       CASE WHEN p.status = 'REVERSED' THEN 'REVERSED' WHEN p.status = 'POSTED' THEN 'POSTED'
            WHEN p.status IN ('APPROVED', 'POSTING', 'PARTIALLY_POSTED') THEN 'APPROVED' ELSE 'CALCULATED' END
FROM fleet_partner_provider_compensation_items i
JOIN fleet_partner_payroll_periods p ON p.organization_id = i.organization_id AND p.id = i.payroll_period_id
WHERE p.calculation_version >= 1 AND i.calculation_version = p.calculation_version
GROUP BY i.organization_id, i.payroll_period_id, i.membership_id, p.currency, p.calculation_version, p.status
ON CONFLICT DO NOTHING;
