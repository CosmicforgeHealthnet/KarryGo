-- W3 / spec 57.6: budget_lines and cost allocation sources.
--
-- budget_lines: a budget is split into lines by branch, cost centre and
-- category, each with its own allocated, committed and actual amounts. The
-- cost centre is a real reference (cost_centre_id) when the budget's code
-- names a configured cost centre; cost_centre_code is kept because expenses
-- name their cost centre by code.
CREATE TABLE IF NOT EXISTS fleet_partner_budget_lines (
    id               text PRIMARY KEY,
    organization_id  text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    budget_id        text NOT NULL REFERENCES fleet_partner_budgets (id) ON DELETE RESTRICT,
    branch_id        text REFERENCES fleet_partner_branches (id) ON DELETE RESTRICT,
    cost_centre_id   text REFERENCES fleet_partner_cost_centres (id) ON DELETE RESTRICT,
    cost_centre_code text NOT NULL,
    category         text NOT NULL,
    currency         text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    allocated_minor  bigint NOT NULL CHECK (allocated_minor >= 0),
    committed_minor  bigint NOT NULL DEFAULT 0 CHECK (committed_minor >= 0),
    actual_minor     bigint NOT NULL DEFAULT 0 CHECK (actual_minor >= 0),
    created_at       timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_budget_lines_scope
    ON fleet_partner_budget_lines (budget_id, COALESCE(branch_id, ''), cost_centre_code, category);

-- Every existing budget becomes one line; its free-text cost centre is
-- linked to the configured cost centre with that code when one exists.
INSERT INTO fleet_partner_budget_lines
    (id, organization_id, budget_id, cost_centre_id, cost_centre_code, category, currency,
     allocated_minor, committed_minor, actual_minor)
SELECT 'bdl_' || md5(b.id), b.organization_id, b.id,
       (SELECT c.id FROM fleet_partner_cost_centres c
        WHERE c.organization_id = b.organization_id AND c.code = b.cost_centre
        ORDER BY (c.status = 'ACTIVE') DESC, c.created_at LIMIT 1),
       b.cost_centre, b.category, b.currency, b.approved_amount_minor,
       b.committed_amount_projection, b.actual_amount_projection
FROM fleet_partner_budgets b
ON CONFLICT DO NOTHING;

-- Cost allocations may now split fuel, work-order and payroll costs too.
ALTER TABLE fleet_partner_cost_allocations DROP CONSTRAINT IF EXISTS fleet_partner_cost_allocations_source_type_check;
ALTER TABLE fleet_partner_cost_allocations ADD CONSTRAINT fleet_partner_cost_allocations_source_type_check
    CHECK (source_type IN ('EXPENSE', 'FUEL', 'WORK_ORDER', 'PAYROLL'));
