-- No second approval is required for KarryAm admin actions (owner decision
-- 2026-12-05): the HQ staff member holding the Centralized Admin permission
-- runs the action directly. Campaign operations and exports may therefore be
-- recorded without an HQ approval; a carried approval is still recorded,
-- consumed once and unique.
-- Backward-aware: only NOT NULL is relaxed; existing rows are unaffected.
ALTER TABLE admin_campaign_operations ALTER COLUMN approval_id DROP NOT NULL;
ALTER TABLE admin_exports ALTER COLUMN approval_id DROP NOT NULL;
