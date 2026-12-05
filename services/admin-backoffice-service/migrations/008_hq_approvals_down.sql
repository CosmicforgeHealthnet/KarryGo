-- Reverses 008_hq_approvals.sql. Run only after every HQ-sourced approval row
-- has been retained elsewhere: dropping the columns erases the record of which
-- approvals came from HQ. The Apply runner never executes down files.
ALTER TABLE admin_hq_approvals DROP CONSTRAINT IF EXISTS admin_hq_approvals_hq_source, DROP COLUMN IF EXISTS hq_command_digest, DROP COLUMN IF EXISTS source;
ALTER TABLE admin_command_approvals DROP CONSTRAINT IF EXISTS admin_command_approvals_hq_source, DROP COLUMN IF EXISTS hq_command_digest, DROP COLUMN IF EXISTS source;
