-- Section 66 PROOF-002 / SAFE-001: corrections are new records that point at
-- the record they correct. The corrected record is append-only and stays
-- exactly as it was; each record can be superseded at most once.
ALTER TABLE fleet_partner_proof_records
    ADD COLUMN IF NOT EXISTS supersedes_proof_record_id text REFERENCES fleet_partner_proof_records(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_proof_records_supersedes
    ON fleet_partner_proof_records(organization_id, supersedes_proof_record_id)
    WHERE supersedes_proof_record_id IS NOT NULL;

ALTER TABLE fleet_partner_incident_evidence
    ADD COLUMN IF NOT EXISTS supersedes_evidence_id text REFERENCES fleet_partner_incident_evidence(id) ON DELETE RESTRICT;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_incident_evidence_supersedes
    ON fleet_partner_incident_evidence(organization_id, supersedes_evidence_id)
    WHERE supersedes_evidence_id IS NOT NULL;
