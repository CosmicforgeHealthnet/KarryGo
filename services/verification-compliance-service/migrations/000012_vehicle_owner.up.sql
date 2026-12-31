-- The provider a vehicle belongs to (same source service), so HQ shows a
-- vehicle in its driver's or rider's profile.
ALTER TABLE provider_verification_cases ADD COLUMN IF NOT EXISTS owner_id TEXT;

CREATE OR REPLACE VIEW verification_case_index AS
 SELECT 'vendor-cases'::text AS case_kind, c.id, c.product, c.source_service, c.origin_subject_type AS subject_type, c.origin_subject_id AS subject_id,
        c.organization_id, c.status, c.source_version, c.reason_code, c.created_at, c.updated_at,
        c.dimension, jsonb_array_length(c.document_refs)::bigint AS document_count, c.business_id, NULL::text AS owner_id
   FROM vendor_verification_cases c
 UNION ALL
 SELECT 'organization-submissions', o.id, o.product, o.source_service, o.subject_type, o.subject_id,
        o.organization_id, o.status, o.source_version, NULL::text, o.created_at, o.updated_at,
        NULL::text, NULL::bigint, NULL::text, NULL::text
   FROM organization_verification_submissions o
 UNION ALL
 SELECT 'asset-capability-cases', a.id, a.product, a.source_service, a.subject_type, a.subject_id,
        a.organization_id, a.status, a.source_version, NULLIF(a.reason_code,''), a.created_at, a.updated_at,
        NULL::text, NULL::bigint, NULL::text, NULL::text
   FROM asset_capability_cases a
 UNION ALL
 SELECT 'provider-cases', p.id, p.product, p.source_service, p.subject_type, p.subject_id,
        p.organization_id, p.status, p.source_version, p.reason_code, p.created_at, p.updated_at,
        NULL::text, (SELECT count(*) FROM provider_verification_case_documents d WHERE d.case_id = p.id), NULL::text, p.owner_id
   FROM provider_verification_cases p;
