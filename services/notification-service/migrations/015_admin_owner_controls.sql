-- HQ control of notification-service through the private Admin Bridge.
--
-- NOTE ON RE-RUNNING: the runner applies every file on every start, with no
-- tracker. Every statement below is a no-op the second time. The reversal
-- lives in migrations/down/015_admin_owner_controls.down.sql.
--
-- Adds the shared owner command decision ledger, an administrative version on
-- messages (RESEND_MESSAGE) and templates (UPSERT/DISABLE/ENABLE_TEMPLATE),
-- immutable template content versions, the template catalogue subject and an
-- append-only record of every administrative resend. The owner context and
-- read-audit tables already exist (migration 010).
SELECT pg_advisory_xact_lock(hashtextextended('notification-service:migration:015', 0));

ALTER TABLE notification_messages ADD COLUMN IF NOT EXISTS admin_version bigint NOT NULL DEFAULT 1;
ALTER TABLE notification_templates ADD COLUMN IF NOT EXISTS admin_version bigint NOT NULL DEFAULT 1;
ALTER TABLE notification_templates ADD COLUMN IF NOT EXISTS content_version bigint NOT NULL DEFAULT 1;
ALTER TABLE notification_templates ADD COLUMN IF NOT EXISTS catalogue_id text NOT NULL DEFAULT 'karryam';
ALTER TABLE notification_templates ADD COLUMN IF NOT EXISTS updated_by text;
DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'notification_messages_admin_version_positive') THEN
        ALTER TABLE notification_messages ADD CONSTRAINT notification_messages_admin_version_positive CHECK (admin_version > 0);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'notification_templates_versions_positive') THEN
        ALTER TABLE notification_templates ADD CONSTRAINT notification_templates_versions_positive CHECK (admin_version > 0 AND content_version > 0);
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS notification_template_catalogues (
    id         text PRIMARY KEY,
    status     text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE')),
    version    bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO notification_template_catalogues (id) VALUES ('karryam') ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS notification_template_versions (
    key              text NOT NULL,
    locale           text NOT NULL,
    content_version  bigint NOT NULL CHECK (content_version > 0),
    title            text NOT NULL,
    body             text NOT NULL,
    default_channels jsonb NOT NULL,
    content_sha256   text NOT NULL CHECK (content_sha256 ~ '^[0-9a-f]{64}$'),
    action           text NOT NULL,
    staff_ref        text NOT NULL,
    reason_code      text NOT NULL,
    operation_id     uuid,
    created_at       timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (key, locale, content_version)
);
-- Seeded templates become content version 1.
INSERT INTO notification_template_versions (key, locale, content_version, title, body, default_channels, content_sha256, action, staff_ref, reason_code)
SELECT t.key, t.locale, 1, t.title, t.body, t.default_channels,
       encode(sha256(convert_to(t.title, 'UTF8') || '\x00'::bytea || convert_to(t.body, 'UTF8') || '\x00'::bytea || convert_to(t.default_channels::text, 'UTF8')), 'hex'),
       'SEEDED', 'migration', 'SEEDED'
FROM notification_templates t
ON CONFLICT (key, locale, content_version) DO NOTHING;

CREATE TABLE IF NOT EXISTS notification_admin_actions (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    subject_kind  text NOT NULL,
    subject_ref   text NOT NULL,
    action        text NOT NULL,
    prior_state   text NOT NULL,
    resulting_state text NOT NULL,
    affected      integer NOT NULL DEFAULT 0 CHECK (affected >= 0),
    staff_ref     text NOT NULL,
    reason_code   text NOT NULL,
    operation_id  uuid NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS notification_admin_actions_subject ON notification_admin_actions (subject_ref, created_at DESC);

CREATE OR REPLACE FUNCTION reject_notification_admin_evidence_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Notification administrative evidence is append-only'; END $$;
DROP TRIGGER IF EXISTS notification_template_versions_immutable ON notification_template_versions;
CREATE TRIGGER notification_template_versions_immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON notification_template_versions
    FOR EACH STATEMENT EXECUTE FUNCTION reject_notification_admin_evidence_mutation();
DROP TRIGGER IF EXISTS notification_admin_actions_immutable ON notification_admin_actions;
CREATE TRIGGER notification_admin_actions_immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON notification_admin_actions
    FOR EACH STATEMENT EXECUTE FUNCTION reject_notification_admin_evidence_mutation();

CREATE OR REPLACE VIEW notification_template_catalogue_overview AS
SELECT c.id, c.status, c.version, c.created_at, c.updated_at,
       (SELECT count(*) FROM notification_templates t WHERE t.catalogue_id = c.id)::bigint AS templates_total,
       (SELECT count(*) FROM notification_templates t WHERE t.catalogue_id = c.id AND t.active)::bigint AS templates_active
FROM notification_template_catalogues c;

-- shared/go/admincommand/schema.sql, verbatim.
-- shared-template-sha256: 6b244aa0dce15e2f7300c9b461c4393b0dc0d81d7c25cb9f24d3030e09bd0f29
-- Source-owned administrative command decision record. Install only through
-- the consuming owner's normal migration runner; each owner keeps its own
-- immutable copy in its own database. The Admin Bridge never connects here.
CREATE TABLE IF NOT EXISTS admin_owner_command_decisions (
 idempotency_key text PRIMARY KEY,
 operation_id uuid NOT NULL UNIQUE,
 decision_id uuid NOT NULL UNIQUE,
 owner text NOT NULL,
 contract text NOT NULL,
 subject_kind text NOT NULL,
 subject_id text NOT NULL,
 case_ref text NOT NULL DEFAULT '',
 action text NOT NULL,
 version_scope text NOT NULL CHECK (version_scope IN ('SUBJECT','CASE')),
 version_key text NOT NULL,
 recorded_version bigint NOT NULL CHECK (recorded_version > 0),
 operation_digest text NOT NULL CHECK (operation_digest ~ '^[0-9a-f]{64}$'),
 intent_digest text NOT NULL CHECK (intent_digest ~ '^[0-9a-f]{64}$'),
 approval_id uuid UNIQUE,
 approver_ref text,
 staff_ref text NOT NULL,
 purpose_code text NOT NULL,
 product text NOT NULL,
 market text NOT NULL,
 zone text NOT NULL,
 organization_ref text NOT NULL,
 tenant_ref text NOT NULL,
 policy_id text NOT NULL,
 policy_version bigint NOT NULL CHECK (policy_version > 0),
 policy_checksum text NOT NULL CHECK (policy_checksum ~ '^[0-9a-f]{64}$'),
 receipt jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK ((approval_id IS NULL) = (approver_ref IS NULL)),
 CHECK (approver_ref IS NULL OR approver_ref <> staff_ref),
 UNIQUE (owner, subject_kind, subject_id, version_scope, version_key, recorded_version)
);
CREATE INDEX IF NOT EXISTS admin_owner_command_decisions_subject ON admin_owner_command_decisions(owner, subject_kind, subject_id, created_at DESC);
CREATE OR REPLACE FUNCTION reject_admin_owner_command_decision_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Owner administrative command decisions are append-only'; END $$;
DROP TRIGGER IF EXISTS admin_owner_command_decisions_immutable ON admin_owner_command_decisions;
CREATE TRIGGER admin_owner_command_decisions_immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON admin_owner_command_decisions FOR EACH STATEMENT EXECUTE FUNCTION reject_admin_owner_command_decision_mutation();
