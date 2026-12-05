-- Reverses 009_pricing_hq_approvals.sql. PRICING approval rows are durable
-- evidence and cannot be deleted (admin_hq_approval_guard); the restored check
-- is NOT VALID so they survive while new PRICING rows are refused again.
-- The Apply runner never executes down files.
ALTER TABLE admin_hq_approvals DROP CONSTRAINT IF EXISTS admin_hq_approvals_kind_check;
ALTER TABLE admin_hq_approvals ADD CONSTRAINT admin_hq_approvals_kind_check CHECK (kind IN ('CAMPAIGN','EXPORT')) NOT VALID;
