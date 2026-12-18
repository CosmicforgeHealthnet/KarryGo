-- The private media object behind each vendor onboarding document of a case
-- ({"vdoc_...": "mobj_..."}), so HQ can view the file it is deciding on.
ALTER TABLE vendor_verification_cases ADD COLUMN IF NOT EXISTS document_files JSONB NOT NULL DEFAULT '{}'::jsonb;
