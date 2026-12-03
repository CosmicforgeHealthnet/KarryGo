-- Appendix B (W2): inspection results FAIL_NONCRITICAL and FAIL_CRITICAL.
-- New rows are written with the new values; the legacy FAIL and
-- CRITICAL_FAIL stay valid so existing rows (and the append-only item
-- results) are never rewritten. Readers normalize both spellings.
ALTER TABLE fleet_partner_inspections DROP CONSTRAINT IF EXISTS fleet_partner_inspections_overall_result_check;
ALTER TABLE fleet_partner_inspections ADD CONSTRAINT fleet_partner_inspections_overall_result_check
    CHECK (overall_result IN ('PASS','PASS_WITH_ADVISORY','FAIL_NONCRITICAL','FAIL_CRITICAL','FAIL','CRITICAL_FAIL'));
