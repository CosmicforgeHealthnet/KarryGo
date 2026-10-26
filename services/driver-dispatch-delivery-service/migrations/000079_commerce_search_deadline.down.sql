ALTER TABLE commerce_missions
    DROP COLUMN IF EXISTS ever_assigned,
    DROP COLUMN IF EXISTS search_deadline_at;
