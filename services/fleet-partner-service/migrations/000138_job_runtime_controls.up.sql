-- W7 Section 62.13: operator pause/resume per job type. A paused type keeps
-- queueing; the claim skips it until it is resumed. Changes are audited in
-- fleet_partner_platform_operator_audit (000165).
CREATE TABLE IF NOT EXISTS fleet_partner_job_type_controls (
 job_type text PRIMARY KEY CHECK (job_type <> ''),
 paused boolean NOT NULL DEFAULT false,
 reason text NOT NULL DEFAULT '',
 updated_by text NOT NULL DEFAULT '',
 updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_fleet_jobs_claimable
 ON fleet_partner_jobs (priority DESC, scheduled_at)
 WHERE status IN ('PENDING','RETRY_SCHEDULED');
CREATE INDEX IF NOT EXISTS idx_fleet_jobs_expired_leases
 ON fleet_partner_jobs (lease_expires_at)
 WHERE status IN ('CLAIMED','RUNNING');
