-- Reverses 011_partner_secure_admin.sql. Run only after the owner admin
-- decision ledger, read audit and context history have been retained
-- elsewhere: they are append-only evidence. Partner columns are dropped last.
DROP TRIGGER IF EXISTS partner_api_keys_admin_version ON partner_api_keys;
DROP TRIGGER IF EXISTS partner_accounts_admin_version ON partner_accounts;
DROP FUNCTION IF EXISTS partner_admin_bump_version();
ALTER TABLE partner_api_keys DROP COLUMN IF EXISTS revoked_by_platform, DROP COLUMN IF EXISTS version;
ALTER TABLE partner_accounts DROP COLUMN IF EXISTS platform_suspension_reason, DROP COLUMN IF EXISTS pre_suspension_status, DROP COLUMN IF EXISTS version;
DROP TABLE IF EXISTS admin_owner_command_decisions;
DROP FUNCTION IF EXISTS reject_admin_owner_command_decision_mutation() CASCADE;
DROP TABLE IF EXISTS admin_owner_read_audit;
DROP FUNCTION IF EXISTS reject_admin_owner_read_audit_mutation() CASCADE;
DROP TABLE IF EXISTS admin_owner_context_preparation_audit;
DROP TABLE IF EXISTS admin_owner_read_nonces;
DROP TABLE IF EXISTS admin_owner_policy_revisions;
DROP TABLE IF EXISTS admin_owner_context_history;
DROP TABLE IF EXISTS admin_owner_context_heads;
DROP FUNCTION IF EXISTS reject_admin_owner_context_history_mutation() CASCADE;
