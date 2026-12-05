ALTER TABLE vehicles DROP COLUMN IF EXISTS verification_status;
DROP TABLE IF EXISTS verification_subject_decisions;
DROP TABLE IF EXISTS verification_decision_inbox;
DROP TABLE IF EXISTS verification_intake_outbox;
