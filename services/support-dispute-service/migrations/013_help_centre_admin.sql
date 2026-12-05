-- Help centre management from Centralized Admin (HQ).
--
-- NOTE ON RE-RUNNING: the runner applies every file on every start, so every
-- statement below is a no-op the second time. The reversal lives in
-- migrations/down/013_help_centre_admin.down.sql.
--
-- The help centre is the administrative subject every FAQ command addresses;
-- an article (by UUID) or category (by code) is the case, fenced on its own
-- admin_version. help_content_history keeps every content change immutable.
SELECT pg_advisory_xact_lock(hashtextextended('support-dispute-service:migration:013', 0));

CREATE TABLE IF NOT EXISTS help_centres (
    id         text PRIMARY KEY,
    status     text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE')),
    version    bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO help_centres (id) VALUES ('karryam') ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS help_categories (
    code           text PRIMARY KEY CHECK (code ~ '^[a-z][a-z0-9_-]{0,31}$'),
    help_centre_id text NOT NULL DEFAULT 'karryam' REFERENCES help_centres (id),
    name           text NOT NULL,
    description    text,
    sort_order     integer NOT NULL DEFAULT 0 CHECK (sort_order >= 0),
    status         text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'RETIRED')),
    admin_version  bigint NOT NULL DEFAULT 1 CHECK (admin_version > 0),
    created_by     text,
    updated_by     text,
    created_at     timestamptz NOT NULL DEFAULT now(),
    updated_at     timestamptz NOT NULL DEFAULT now()
);

-- Categories already used by published articles become managed categories.
INSERT INTO help_categories (code, name)
SELECT DISTINCT a.category, initcap(replace(replace(a.category, '_', ' '), '-', ' '))
FROM help_articles a
WHERE a.category ~ '^[a-z][a-z0-9_-]{0,31}$'
ON CONFLICT (code) DO NOTHING;

ALTER TABLE help_articles ADD COLUMN IF NOT EXISTS help_centre_id text NOT NULL DEFAULT 'karryam';
ALTER TABLE help_articles ADD COLUMN IF NOT EXISTS admin_version bigint NOT NULL DEFAULT 1;
ALTER TABLE help_articles ADD COLUMN IF NOT EXISTS published_at timestamptz;
ALTER TABLE help_articles ADD COLUMN IF NOT EXISTS created_by text;
ALTER TABLE help_articles ADD COLUMN IF NOT EXISTS updated_by text;
UPDATE help_articles SET published_at = created_at WHERE is_published AND published_at IS NULL;
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'help_articles_help_centre_fk') THEN
        ALTER TABLE help_articles ADD CONSTRAINT help_articles_help_centre_fk FOREIGN KEY (help_centre_id) REFERENCES help_centres (id);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'help_articles_admin_version_positive') THEN
        ALTER TABLE help_articles ADD CONSTRAINT help_articles_admin_version_positive CHECK (admin_version > 0);
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS help_content_history (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    item_kind       text NOT NULL CHECK (item_kind IN ('ARTICLE', 'CATEGORY')),
    item_ref        text NOT NULL,
    action          text NOT NULL,
    prior_state     text NOT NULL,
    resulting_state text NOT NULL,
    version         bigint NOT NULL CHECK (version > 0),
    title           text,
    body            text,
    content_sha256  text CHECK (content_sha256 IS NULL OR content_sha256 ~ '^[0-9a-f]{64}$'),
    staff_ref       text NOT NULL,
    reason_code     text NOT NULL,
    operation_id    uuid NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (item_kind, item_ref, version)
);
CREATE INDEX IF NOT EXISTS help_content_history_item ON help_content_history (item_ref, created_at DESC);
CREATE OR REPLACE FUNCTION reject_help_content_history_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Help centre content history is append-only'; END $$;
DROP TRIGGER IF EXISTS help_content_history_immutable ON help_content_history;
CREATE TRIGGER help_content_history_immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON help_content_history
    FOR EACH STATEMENT EXECUTE FUNCTION reject_help_content_history_mutation();

CREATE OR REPLACE VIEW help_centre_overview AS
SELECT hc.id, hc.status, hc.version, hc.created_at, hc.updated_at,
       (SELECT count(*) FROM help_articles a WHERE a.help_centre_id = hc.id)::bigint AS articles_total,
       (SELECT count(*) FROM help_articles a WHERE a.help_centre_id = hc.id AND a.is_published)::bigint AS articles_published,
       (SELECT count(*) FROM help_categories c WHERE c.help_centre_id = hc.id AND c.status = 'ACTIVE')::bigint AS categories_active
FROM help_centres hc;
