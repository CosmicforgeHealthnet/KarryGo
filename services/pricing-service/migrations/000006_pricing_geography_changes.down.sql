-- Reverse of 000006. Approval requests for geography changes are evidence and
-- are not deleted; the restored subject check is NOT VALID so existing rows
-- survive while new GEOGRAPHY_CHANGE requests are refused again.
DROP TRIGGER IF EXISTS pricing_geography_change_events_append_only ON pricing_geography_change_events;
DROP TABLE IF EXISTS pricing_geography_change_events;
DROP TRIGGER IF EXISTS pricing_geography_changes_guard ON pricing_geography_changes;
DROP TABLE IF EXISTS pricing_geography_changes;
DROP FUNCTION IF EXISTS pricing_guard_geography_change();

ALTER TABLE pricing_approval_requests DROP CONSTRAINT IF EXISTS pricing_approval_requests_subject_type_check;
ALTER TABLE pricing_approval_requests ADD CONSTRAINT pricing_approval_requests_subject_type_check
    CHECK (subject_type IN ('POLICY_VERSION', 'ROLLBACK', 'ROLLOUT', 'MARKET_UNFREEZE', 'INDEX_BATCH', 'INDEX_OVERRIDE')) NOT VALID;
