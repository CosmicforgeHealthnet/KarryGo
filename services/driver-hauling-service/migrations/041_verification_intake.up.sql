-- C6: HQ verification intake (verificationintake.SourceSchema, embedded verbatim).
CREATE TABLE IF NOT EXISTS verification_intake_outbox (
 id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
 idempotency_key TEXT NOT NULL UNIQUE,
 subject_type TEXT NOT NULL,
 subject_id TEXT NOT NULL,
 submission_ref TEXT NOT NULL,
 payload JSONB NOT NULL,
 delivery_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (delivery_status IN ('PENDING','FAILED','DELIVERED','DEAD_LETTER')),
 attempts INTEGER NOT NULL DEFAULT 0,
 next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 lease_owner TEXT,
 lease_expires_at TIMESTAMPTZ,
 last_error TEXT,
 case_id TEXT,
 delivered_at TIMESTAMPTZ,
 created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 UNIQUE (subject_type, subject_id, submission_ref)
);
CREATE INDEX IF NOT EXISTS verification_intake_outbox_due_idx
 ON verification_intake_outbox (delivery_status, next_attempt_at) WHERE delivery_status IN ('PENDING','FAILED');
CREATE TABLE IF NOT EXISTS verification_decision_inbox (
 event_id TEXT PRIMARY KEY,
 case_id TEXT NOT NULL,
 subject_type TEXT NOT NULL,
 subject_id TEXT NOT NULL,
 decision TEXT NOT NULL,
 source_version BIGINT NOT NULL,
 outcome TEXT NOT NULL,
 received_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS verification_subject_decisions (
 subject_type TEXT NOT NULL,
 subject_id TEXT NOT NULL,
 case_id TEXT NOT NULL,
 source_version BIGINT NOT NULL,
 decision TEXT NOT NULL,
 status TEXT NOT NULL,
 reason_code TEXT,
 decided_at TIMESTAMPTZ NOT NULL,
 updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
 PRIMARY KEY (subject_type, subject_id)
);

-- Hauling had no verification status at all. Providers whose onboarding is
-- already complete (approved under the old local process) and their active
-- trucks keep working as verified; everyone else is reviewed by HQ.
ALTER TABLE truck_providers ADD COLUMN IF NOT EXISTS verification_status TEXT NOT NULL DEFAULT 'unverified'
  CHECK (verification_status IN ('unverified','pending_review','verified','rejected','more_info_required','suspended'));
ALTER TABLE trucks ADD COLUMN IF NOT EXISTS verification_status TEXT NOT NULL DEFAULT 'unverified'
  CHECK (verification_status IN ('unverified','pending_review','verified','rejected','more_info_required','suspended'));
UPDATE truck_providers SET verification_status = 'verified' WHERE onboarding_status = 'complete' AND verification_status = 'unverified';
UPDATE trucks t SET verification_status = 'verified'
  FROM truck_providers p WHERE p.id = t.provider_id AND p.onboarding_status = 'complete' AND t.status = 'active' AND t.verification_status = 'unverified';
