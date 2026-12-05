-- No second approval is required for KarryAm admin actions (owner decision
-- 2026-12-05): the HQ staff member holding the Centralized Admin permission
-- adjusts a wallet directly. The adjustment is still a balanced journal under
-- the WALLET_ADJUSTMENT_APPROVAL policy; a carried HQ approval is still
-- recorded, and its approver can never be the executing staff member.
-- Backward-aware: only NOT NULL is relaxed; existing rows are unaffected.
ALTER TABLE wallet_adjustments ALTER COLUMN approval_id DROP NOT NULL;
ALTER TABLE wallet_adjustments ALTER COLUMN approver_ref DROP NOT NULL;
ALTER TABLE wallet_adjustments DROP CONSTRAINT IF EXISTS wallet_adjustments_approval_pair;
ALTER TABLE wallet_adjustments ADD CONSTRAINT wallet_adjustments_approval_pair CHECK ((approval_id IS NULL) = (approver_ref IS NULL));
