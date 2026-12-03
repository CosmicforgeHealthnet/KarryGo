-- W5 / spec 56 and 64.3: privacy requests that execute, the restricted
-- (medical/safety) tier of workforce notes, and the PRIVACY_SUBJECT and
-- AUDIT_EVENTS export datasets.

-- Execution state of an approved EXPORT or ERASURE. A request completed by an
-- operator with a hand-written report keeps completion_source MANUAL.
ALTER TABLE fleet_partner_privacy_requests
    ADD COLUMN IF NOT EXISTS execution_status text NOT NULL DEFAULT 'NOT_REQUIRED'
        CHECK (execution_status IN ('NOT_REQUIRED', 'QUEUED', 'RUNNING', 'SUCCEEDED', 'FAILED')),
    ADD COLUMN IF NOT EXISTS execution_attempts integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS execution_error text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS execution_lease_expires_at timestamptz,
    ADD COLUMN IF NOT EXISTS execution_available_at timestamptz,
    ADD COLUMN IF NOT EXISTS export_job_id text,
    ADD COLUMN IF NOT EXISTS completion_source text NOT NULL DEFAULT 'MANUAL'
        CHECK (completion_source IN ('MANUAL', 'EXECUTION'));
CREATE INDEX IF NOT EXISTS idx_fleet_privacy_requests_execution
    ON fleet_partner_privacy_requests (execution_status, execution_available_at)
    WHERE execution_status IN ('QUEUED', 'RUNNING');

-- One row per field an erasure touched or deliberately kept, so the
-- completion report can be proven field by field. Values are never stored.
CREATE TABLE fleet_partner_privacy_erasure_actions (
    id                 text PRIMARY KEY,
    organization_id    text NOT NULL REFERENCES fleet_partner_organizations(id) ON DELETE RESTRICT,
    privacy_request_id text NOT NULL REFERENCES fleet_partner_privacy_requests(id) ON DELETE RESTRICT,
    target_table       text NOT NULL,
    target_field       text NOT NULL,
    record_id          text NOT NULL,
    retention_class    text NOT NULL,
    action             text NOT NULL CHECK (action IN ('ANONYMIZED', 'RETAINED')),
    reason             text NOT NULL DEFAULT '',
    occurred_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_fleet_privacy_erasure_actions_request ON fleet_partner_privacy_erasure_actions (organization_id, privacy_request_id);
CREATE TRIGGER trg_fleet_privacy_erasure_actions_append_only BEFORE UPDATE OR DELETE ON fleet_partner_privacy_erasure_actions
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();

-- Spec 64.3: the restricted tier. The note text is sealed with field
-- encryption (fieldcrypto envelope); reading it needs its own permission and
-- every read is audited. An erased MEDICAL note keeps its row (category,
-- author, dates) but loses its content; SAFETY notes are safety evidence
-- and are retained.
CREATE TABLE fleet_partner_workforce_restricted_notes (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations(id) ON DELETE RESTRICT,
    membership_id   text NOT NULL REFERENCES fleet_partner_organization_provider_memberships(id) ON DELETE RESTRICT,
    category        text NOT NULL CHECK (category IN ('MEDICAL', 'SAFETY')),
    note_sealed     text,
    created_by      text NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    erased_at       timestamptz,
    erased_reason   text NOT NULL DEFAULT '',
    CHECK ((erased_at IS NULL) = (note_sealed IS NOT NULL))
);
CREATE INDEX idx_fleet_restricted_notes_member ON fleet_partner_workforce_restricted_notes (organization_id, membership_id, created_at DESC);

DO $$ DECLARE c text; BEGIN
  SELECT conname INTO c FROM pg_constraint WHERE conrelid='fleet_partner_export_jobs'::regclass AND contype='c' AND pg_get_constraintdef(oid) ILIKE '%export_type%';
  IF c IS NOT NULL THEN EXECUTE 'ALTER TABLE fleet_partner_export_jobs DROP CONSTRAINT '||quote_ident(c); END IF;
END $$;
ALTER TABLE fleet_partner_export_jobs ADD CONSTRAINT fleet_partner_export_jobs_export_type_check_w5
  CHECK (export_type IN ('ORDERS','SHIPMENTS','PROVIDERS_WORKFORCE','ASSETS_MAINTENANCE','WAREHOUSE_INVENTORY','COMPLIANCE_INCIDENTS','INVOICES_RECEIVABLES','FULFILMENT_ORDERS','SUPPORT_CASE_PROJECTIONS','PRIVACY_SUBJECT','AUDIT_EVENTS'));

INSERT INTO fleet_partner_permissions(code,category,description,is_active) VALUES
('workforce.restricted_notes.read','section64','Read restricted medical and safety notes',true),
('workforce.restricted_notes.manage','section64','Record restricted medical and safety notes',true)
ON CONFLICT(code) DO UPDATE SET category=excluded.category,description=excluded.description,is_active=true;
INSERT INTO fleet_partner_role_permissions(role_id,permission_code)
SELECT r.id,p.code FROM fleet_partner_roles r JOIN fleet_partner_permissions p ON p.code IN('workforce.restricted_notes.read','workforce.restricted_notes.manage')
WHERE r.id IN('rol_system_owner','rol_system_compliance') ON CONFLICT DO NOTHING;
