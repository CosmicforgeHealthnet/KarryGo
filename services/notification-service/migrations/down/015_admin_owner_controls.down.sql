-- Reverses 015_admin_owner_controls.sql. Run by hand, deliberately. Refused
-- once any administrative decision, template version or resend is recorded.
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM admin_owner_command_decisions) OR EXISTS (SELECT 1 FROM notification_admin_actions)
       OR EXISTS (SELECT 1 FROM notification_template_versions WHERE action <> 'SEEDED') THEN
        RAISE EXCEPTION 'Notification administrative evidence cannot be rolled back';
    END IF;
END $$;
DROP TRIGGER IF EXISTS admin_owner_command_decisions_immutable ON admin_owner_command_decisions;
DROP TABLE IF EXISTS admin_owner_command_decisions;
DROP FUNCTION IF EXISTS reject_admin_owner_command_decision_mutation();
DROP VIEW IF EXISTS notification_template_catalogue_overview;
DROP TRIGGER IF EXISTS notification_admin_actions_immutable ON notification_admin_actions;
DROP TABLE IF EXISTS notification_admin_actions;
DROP TRIGGER IF EXISTS notification_template_versions_immutable ON notification_template_versions;
DROP TABLE IF EXISTS notification_template_versions;
DROP FUNCTION IF EXISTS reject_notification_admin_evidence_mutation();
DROP TABLE IF EXISTS notification_template_catalogues;
ALTER TABLE notification_templates DROP CONSTRAINT IF EXISTS notification_templates_versions_positive;
ALTER TABLE notification_messages DROP CONSTRAINT IF EXISTS notification_messages_admin_version_positive;
ALTER TABLE notification_templates DROP COLUMN IF EXISTS updated_by;
ALTER TABLE notification_templates DROP COLUMN IF EXISTS catalogue_id;
ALTER TABLE notification_templates DROP COLUMN IF EXISTS content_version;
ALTER TABLE notification_templates DROP COLUMN IF EXISTS admin_version;
ALTER TABLE notification_messages DROP COLUMN IF EXISTS admin_version;
