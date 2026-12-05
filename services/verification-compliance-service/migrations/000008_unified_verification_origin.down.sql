-- Provider/vehicle decisions are evidence. Refuse to discard them; an
-- operator must archive the cases before this rollback can proceed.
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM provider_verification_case_history WHERE decision <> 'SUBMITTED') THEN
  RAISE EXCEPTION 'provider verification decisions exist; archive before rolling back 000008';
 END IF;
END $$;
DELETE FROM verification_admin_staff_grants WHERE permission IN ('verification.provider_cases.read','verification.provider_case_documents.read','verification.provider_case_history.read','verification.cases.read','verification.outcomes.read');
ALTER TABLE verification_admin_staff_grants DROP CONSTRAINT IF EXISTS verification_admin_staff_grants_permission_check;
ALTER TABLE verification_admin_staff_grants ADD CONSTRAINT verification_admin_staff_grants_permission_check CHECK (permission IN (
  'verification.vendor_cases.read','verification.findings.read','verification.asset_cases.read',
  'verification.organization_submissions.read','verification.case.review','verification.case.decide'));
DROP VIEW IF EXISTS verification_outcome_feed;
DROP VIEW IF EXISTS verification_case_index;
DROP INDEX IF EXISTS verification_outbox_provider_delivery_idx;
DROP TABLE IF EXISTS provider_verification_case_history;
DROP TABLE IF EXISTS provider_verification_case_documents;
DROP TABLE IF EXISTS provider_verification_cases;
ALTER TABLE asset_capability_cases DROP COLUMN IF EXISTS organization_id, DROP COLUMN IF EXISTS subject_id, DROP COLUMN IF EXISTS subject_type, DROP COLUMN IF EXISTS source_service, DROP COLUMN IF EXISTS product;
ALTER TABLE organization_verification_submissions DROP COLUMN IF EXISTS subject_id, DROP COLUMN IF EXISTS subject_type, DROP COLUMN IF EXISTS source_service, DROP COLUMN IF EXISTS product;
ALTER TABLE vendor_verification_cases DROP COLUMN IF EXISTS organization_id, DROP COLUMN IF EXISTS origin_subject_id, DROP COLUMN IF EXISTS origin_subject_type, DROP COLUMN IF EXISTS source_service, DROP COLUMN IF EXISTS product;
