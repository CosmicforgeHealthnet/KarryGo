UPDATE fleet_partner_inspections SET overall_result = 'FAIL' WHERE overall_result = 'FAIL_NONCRITICAL';
UPDATE fleet_partner_inspections SET overall_result = 'CRITICAL_FAIL' WHERE overall_result = 'FAIL_CRITICAL';
ALTER TABLE fleet_partner_inspections DROP CONSTRAINT IF EXISTS fleet_partner_inspections_overall_result_check;
ALTER TABLE fleet_partner_inspections ADD CONSTRAINT fleet_partner_inspections_overall_result_check
    CHECK (overall_result IN ('PASS','PASS_WITH_ADVISORY','FAIL','CRITICAL_FAIL'));
