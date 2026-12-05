-- Reverses 010_optional_hq_approvals.sql. Rows recorded without an approval
-- are durable evidence (admin_exports is immutable), so NOT NULL can only be
-- restored once none remain. The Apply runner never executes down files.
ALTER TABLE admin_campaign_operations ALTER COLUMN approval_id SET NOT NULL;
ALTER TABLE admin_exports ALTER COLUMN approval_id SET NOT NULL;
