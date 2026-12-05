-- C6: one verification inbox for HQ. Every case, whatever family it lives in,
-- carries its origin: product, source service, subject type, subject id and
-- (optionally) organization. Existing rows are labelled by the column
-- defaults/expressions below in the same statement that adds them.
SELECT pg_advisory_xact_lock(hashtextextended('verification-compliance-service:migration:008', 0));

-- 1. Vendor cases (vendor-service). The vendor's own subject_type stays; the
-- origin label maps it onto the platform vocabulary.
ALTER TABLE vendor_verification_cases
 ADD COLUMN IF NOT EXISTS product TEXT NOT NULL DEFAULT 'karryam' CHECK (product = 'karryam'),
 ADD COLUMN IF NOT EXISTS source_service TEXT NOT NULL DEFAULT 'vendor-service',
 ADD COLUMN IF NOT EXISTS origin_subject_type TEXT GENERATED ALWAYS AS (CASE subject_type
   WHEN 'BRANCH' THEN 'VENDOR_BRANCH' WHEN 'BRANCH_CAPABILITY' THEN 'VENDOR_BRANCH'
   WHEN 'BRAND' THEN 'BRAND' ELSE 'VENDOR' END) STORED,
 ADD COLUMN IF NOT EXISTS origin_subject_id TEXT GENERATED ALWAYS AS (CASE
   WHEN subject_type IN ('BRANCH','BRANCH_CAPABILITY','BRAND') THEN subject_ref ELSE business_id END) STORED,
 ADD COLUMN IF NOT EXISTS organization_id TEXT;

-- 2. Company submissions (fleet-partner-service).
ALTER TABLE organization_verification_submissions
 ADD COLUMN IF NOT EXISTS product TEXT NOT NULL DEFAULT 'karryam' CHECK (product = 'karryam'),
 ADD COLUMN IF NOT EXISTS source_service TEXT NOT NULL DEFAULT 'fleet-partner-service',
 ADD COLUMN IF NOT EXISTS subject_type TEXT GENERATED ALWAYS AS ('COMPANY') STORED,
 ADD COLUMN IF NOT EXISTS subject_id TEXT GENERATED ALWAYS AS (organization_id) STORED;

-- 3. Asset capability certification (vehicles of taxi/dispatch/hauling).
ALTER TABLE asset_capability_cases
 ADD COLUMN IF NOT EXISTS product TEXT NOT NULL DEFAULT 'karryam' CHECK (product = 'karryam'),
 ADD COLUMN IF NOT EXISTS source_service TEXT GENERATED ALWAYS AS (CASE authority
   WHEN 'TAXI' THEN 'driver-taxi-service' WHEN 'DISPATCH' THEN 'driver-dispatch-delivery-service'
   ELSE 'driver-hauling-service' END) STORED,
 ADD COLUMN IF NOT EXISTS subject_type TEXT GENERATED ALWAYS AS ('VEHICLE') STORED,
 ADD COLUMN IF NOT EXISTS subject_id TEXT GENERATED ALWAYS AS (asset_id) STORED,
 ADD COLUMN IF NOT EXISTS organization_id TEXT;

-- 4. Provider and vehicle cases opened through the generic intake.
CREATE TABLE IF NOT EXISTS provider_verification_cases (
 id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 product TEXT NOT NULL DEFAULT 'karryam' CHECK (product = 'karryam'),
 source_service TEXT NOT NULL CHECK (source_service IN ('driver-dispatch-delivery-service','driver-taxi-service','driver-hauling-service')),
 subject_type TEXT NOT NULL CHECK (subject_type IN ('DISPATCH_RIDER','TAXI_DRIVER','TRUCK_PROVIDER','VEHICLE')),
 subject_id TEXT NOT NULL CHECK (btrim(subject_id) <> ''),
 organization_id TEXT,
 submission_ref TEXT NOT NULL,
 idempotency_key TEXT NOT NULL UNIQUE,
 request_fingerprint TEXT NOT NULL,
 status TEXT NOT NULL DEFAULT 'PENDING_REVIEW' CHECK (status IN ('PENDING_REVIEW','VERIFIED','REJECTED','MORE_INFO_REQUIRED','SUSPENDED','SUPERSEDED')),
 source_version BIGINT NOT NULL DEFAULT 1 CHECK (source_version > 0),
 reason_code TEXT,
 decided_at TIMESTAMPTZ,
 submitted_at TIMESTAMPTZ NOT NULL,
 created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 UNIQUE (source_service, subject_type, subject_id, submission_ref)
);
CREATE INDEX IF NOT EXISTS provider_verification_cases_queue_idx ON provider_verification_cases (status, created_at);
CREATE INDEX IF NOT EXISTS provider_verification_cases_subject_idx ON provider_verification_cases (source_service, subject_type, subject_id, created_at DESC);

CREATE TABLE IF NOT EXISTS provider_verification_case_documents (
 id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 case_id UUID NOT NULL REFERENCES provider_verification_cases(id),
 ordinal INTEGER NOT NULL,
 document_kind TEXT NOT NULL CHECK (document_kind ~ '^[A-Z][A-Z0-9_]{0,63}$'),
 media_object_id TEXT,
 document_url TEXT,
 content_type TEXT,
 created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 UNIQUE (case_id, ordinal),
 CHECK (media_object_id IS NOT NULL OR document_url IS NOT NULL)
);

CREATE TABLE IF NOT EXISTS provider_verification_case_history (
 id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 case_id UUID NOT NULL REFERENCES provider_verification_cases(id),
 source_version BIGINT NOT NULL,
 decision TEXT NOT NULL CHECK (decision IN ('SUBMITTED','APPROVE','REJECT','REQUEST_MORE_INFO','SUSPEND','SUPERSEDE')),
 status TEXT NOT NULL,
 reason_code TEXT,
 decided_by TEXT,
 operation_ref TEXT,
 created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 UNIQUE (case_id, source_version)
);
DROP TRIGGER IF EXISTS provider_verification_case_history_append_only ON provider_verification_case_history;
CREATE TRIGGER provider_verification_case_history_append_only BEFORE UPDATE OR DELETE OR TRUNCATE ON provider_verification_case_history
 FOR EACH STATEMENT EXECUTE FUNCTION verification_reject_append_only_mutation();
DROP TRIGGER IF EXISTS provider_verification_case_documents_append_only ON provider_verification_case_documents;
CREATE TRIGGER provider_verification_case_documents_append_only BEFORE UPDATE OR DELETE OR TRUNCATE ON provider_verification_case_documents
 FOR EACH STATEMENT EXECUTE FUNCTION verification_reject_append_only_mutation();

CREATE INDEX IF NOT EXISTS verification_outbox_provider_delivery_idx
 ON verification_outbox (delivery_status, next_attempt_at, lease_expires_at)
 WHERE event_type = 'provider.verification.decided.v1';

-- 5. The single inbox: every case family, labelled the same way.
CREATE OR REPLACE VIEW verification_case_index AS
 SELECT 'vendor-cases'::text AS case_kind, c.id, c.product, c.source_service, c.origin_subject_type AS subject_type, c.origin_subject_id AS subject_id,
        c.organization_id, c.status, c.source_version, c.reason_code, c.created_at, c.updated_at
   FROM vendor_verification_cases c
 UNION ALL
 SELECT 'organization-submissions', o.id, o.product, o.source_service, o.subject_type, o.subject_id,
        o.organization_id, o.status, o.source_version, NULL::text, o.created_at, o.updated_at
   FROM organization_verification_submissions o
 UNION ALL
 SELECT 'asset-capability-cases', a.id, a.product, a.source_service, a.subject_type, a.subject_id,
        a.organization_id, a.status, a.source_version, NULLIF(a.reason_code,''), a.created_at, a.updated_at
   FROM asset_capability_cases a
 UNION ALL
 SELECT 'provider-cases', p.id, p.product, p.source_service, p.subject_type, p.subject_id,
        p.organization_id, p.status, p.source_version, p.reason_code, p.created_at, p.updated_at
   FROM provider_verification_cases p;

-- 6. Outcome feed: every recorded decision, newest state per version.
CREATE OR REPLACE VIEW verification_outcome_feed AS
 SELECT h.id, 'vendor-cases'::text AS case_kind, h.case_id, c.product, c.source_service, c.origin_subject_type AS subject_type, c.origin_subject_id AS subject_id,
        c.organization_id, h.status, h.source_version, h.reason_code, h.created_at
   FROM vendor_verification_case_history h JOIN vendor_verification_cases c ON c.id = h.case_id
 UNION ALL
 SELECT h.id, 'provider-cases', h.case_id, c.product, c.source_service, c.subject_type, c.subject_id,
        c.organization_id, h.status, h.source_version, h.reason_code, h.created_at
   FROM provider_verification_case_history h JOIN provider_verification_cases c ON c.id = h.case_id
 UNION ALL
 SELECT d.id, 'asset-capability-cases', d.case_id, c.product, c.source_service, c.subject_type, c.subject_id,
        c.organization_id, d.decision, d.decision_version, NULLIF(d.reason_code,''), d.decided_at
   FROM asset_capability_decisions d JOIN asset_capability_cases c ON c.id = d.case_id
 UNION ALL
 SELECT o.id, 'organization-submissions', o.id, o.product, o.source_service, o.subject_type, o.subject_id,
        o.organization_id, o.status, o.source_version, NULL::text, o.decided_at
   FROM organization_verification_submissions o WHERE o.decided_at IS NOT NULL;

-- 7. Native read grants for the new kinds.
ALTER TABLE verification_admin_staff_grants DROP CONSTRAINT IF EXISTS verification_admin_staff_grants_permission_check;
ALTER TABLE verification_admin_staff_grants ADD CONSTRAINT verification_admin_staff_grants_permission_check CHECK (permission IN (
  'verification.vendor_cases.read','verification.findings.read','verification.asset_cases.read',
  'verification.organization_submissions.read','verification.case.review','verification.case.decide',
  'verification.provider_cases.read','verification.provider_case_documents.read','verification.provider_case_history.read',
  'verification.cases.read','verification.outcomes.read'));
