-- Narrowing the check back fails (it never deletes) when fuel, work-order or payroll allocations exist.
ALTER TABLE fleet_partner_cost_allocations DROP CONSTRAINT IF EXISTS fleet_partner_cost_allocations_source_type_check;
ALTER TABLE fleet_partner_cost_allocations ADD CONSTRAINT fleet_partner_cost_allocations_source_type_check
    CHECK (source_type IN ('EXPENSE'));
DROP TABLE IF EXISTS fleet_partner_budget_lines;
