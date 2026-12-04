DROP INDEX IF EXISTS uq_fleet_incident_evidence_supersedes;
ALTER TABLE fleet_partner_incident_evidence DROP COLUMN IF EXISTS supersedes_evidence_id;
DROP INDEX IF EXISTS uq_fleet_proof_records_supersedes;
ALTER TABLE fleet_partner_proof_records DROP COLUMN IF EXISTS supersedes_proof_record_id;
