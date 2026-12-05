-- Reverses 013_help_centre_admin.sql. Run by hand, deliberately. Refused once
-- any help content change was recorded, so the history is never discarded.
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM help_content_history) THEN
        RAISE EXCEPTION 'Help centre content history cannot be rolled back';
    END IF;
END $$;
DROP VIEW IF EXISTS help_centre_overview;
DROP TRIGGER IF EXISTS help_content_history_immutable ON help_content_history;
DROP TABLE IF EXISTS help_content_history;
DROP FUNCTION IF EXISTS reject_help_content_history_mutation();
ALTER TABLE help_articles DROP CONSTRAINT IF EXISTS help_articles_admin_version_positive;
ALTER TABLE help_articles DROP CONSTRAINT IF EXISTS help_articles_help_centre_fk;
ALTER TABLE help_articles DROP COLUMN IF EXISTS updated_by;
ALTER TABLE help_articles DROP COLUMN IF EXISTS created_by;
ALTER TABLE help_articles DROP COLUMN IF EXISTS published_at;
ALTER TABLE help_articles DROP COLUMN IF EXISTS admin_version;
ALTER TABLE help_articles DROP COLUMN IF EXISTS help_centre_id;
DROP TABLE IF EXISTS help_categories;
DROP TABLE IF EXISTS help_centres;
