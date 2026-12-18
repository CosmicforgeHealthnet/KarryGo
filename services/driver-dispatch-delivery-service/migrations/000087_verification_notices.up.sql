-- New decisions only. Never replay historical decisions as new notices.
CREATE TABLE IF NOT EXISTS verification_notice_outbox (
 event_id text PRIMARY KEY REFERENCES verification_decision_inbox(event_id),
 provider_id text NOT NULL,
 subject_type text NOT NULL,
 decision text NOT NULL,
 attempts integer NOT NULL DEFAULT 0,
 next_attempt_at timestamptz NOT NULL DEFAULT now(),
 sent_at timestamptz
);
CREATE INDEX IF NOT EXISTS verification_notice_due ON verification_notice_outbox(next_attempt_at,event_id) WHERE sent_at IS NULL;
