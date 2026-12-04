-- W5 / spec 64.6: every audit record states its outcome and the keyed hashes
-- of the caller's network address and user agent. Adding the column with a
-- constant default backfills every existing row as SUCCESS without an
-- UPDATE (the append-only trigger forbids updates), because PostgreSQL
-- stores the default as the value of every pre-existing row.
ALTER TABLE fleet_partner_audit_records
    ADD COLUMN IF NOT EXISTS outcome text NOT NULL DEFAULT 'SUCCESS',
    ADD COLUMN IF NOT EXISTS ip_hash text,
    ADD COLUMN IF NOT EXISTS ua_hash text;
ALTER TABLE fleet_partner_audit_records
    ADD CONSTRAINT fleet_partner_audit_records_outcome_check
    CHECK (outcome IN ('SUCCESS', 'DENIED', 'FAILED'));
CREATE INDEX IF NOT EXISTS idx_fleet_partner_audit_denied
    ON fleet_partner_audit_records (organization_id, occurred_at DESC)
    WHERE outcome <> 'SUCCESS';
