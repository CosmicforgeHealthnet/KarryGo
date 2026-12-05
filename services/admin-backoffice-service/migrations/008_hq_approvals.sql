-- Approvals are decided in Centralized Admin (HQ). The Bridge records each HQ
-- approval it receives on the staff assertion as an APPROVED row (source HQ)
-- and consumes it in the transaction that begins the operation. Rows recorded
-- by the retired Bridge-local propose/decide flow keep source BRIDGE and stay
-- readable, but the Bridge no longer consumes them.
-- Backward-aware: existing rows default to BRIDGE with no HQ digest; the
-- immutability guards are unchanged because these columns never change.
ALTER TABLE admin_command_approvals
 ADD COLUMN source text NOT NULL DEFAULT 'BRIDGE' CHECK (source IN ('BRIDGE','HQ')),
 ADD COLUMN hq_command_digest text CHECK (hq_command_digest IS NULL OR hq_command_digest ~ '^sha256:[0-9a-f]{64}$'),
 ADD CONSTRAINT admin_command_approvals_hq_source CHECK ((source='HQ') = (hq_command_digest IS NOT NULL));
ALTER TABLE admin_hq_approvals
 ADD COLUMN source text NOT NULL DEFAULT 'BRIDGE' CHECK (source IN ('BRIDGE','HQ')),
 ADD COLUMN hq_command_digest text CHECK (hq_command_digest IS NULL OR hq_command_digest ~ '^sha256:[0-9a-f]{64}$'),
 ADD CONSTRAINT admin_hq_approvals_hq_source CHECK ((source='HQ') = (hq_command_digest IS NOT NULL));
