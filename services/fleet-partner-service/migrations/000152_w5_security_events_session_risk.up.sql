-- W5 / spec 56: a general Fleet security-event store (authorization
-- denials on high-risk routes, step-up failures, session revocations,
-- rate-limit denials, cross-tenant attempts, session risk) and per-session
-- risk records. Identity material is stored only as keyed hashes; details
-- are redacted before insert. Both tables are append-only.
CREATE TABLE fleet_partner_security_events (
    id              text PRIMARY KEY,
    organization_id text NOT NULL,
    actor_type      text NOT NULL DEFAULT '',
    actor_id        text NOT NULL DEFAULT '',
    session_id      text NOT NULL DEFAULT '',
    event_type      text NOT NULL CHECK (event_type ~ '^[a-z][a-z0-9_.]{2,80}$'),
    severity        text NOT NULL CHECK (severity IN ('INFO', 'WARN', 'CRITICAL')),
    request_id      text NOT NULL DEFAULT '',
    ip_hash         text,
    ua_hash         text,
    details         jsonb NOT NULL DEFAULT '{}'::jsonb,
    occurred_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_fleet_security_events_scope ON fleet_partner_security_events (organization_id, occurred_at DESC, id DESC);
CREATE INDEX idx_fleet_security_events_type ON fleet_partner_security_events (organization_id, event_type, occurred_at DESC);
CREATE INDEX idx_fleet_security_events_session ON fleet_partner_security_events (session_id, event_type, occurred_at DESC) WHERE session_id <> '';
CREATE TRIGGER trg_fleet_security_events_append_only BEFORE UPDATE OR DELETE ON fleet_partner_security_events
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();

CREATE TABLE fleet_partner_session_risk_records (
    id              text PRIMARY KEY,
    organization_id text NOT NULL,
    session_id      text NOT NULL,
    actor_id        text NOT NULL,
    risk_level      text NOT NULL CHECK (risk_level IN ('LOW', 'MEDIUM', 'HIGH')),
    -- Machine-readable rule codes that fired, so every level is explainable.
    reasons         jsonb NOT NULL DEFAULT '[]'::jsonb,
    route           text NOT NULL DEFAULT '',
    request_id      text NOT NULL DEFAULT '',
    ip_hash         text,
    ua_hash         text,
    assessed_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX idx_fleet_session_risk_session ON fleet_partner_session_risk_records (session_id, assessed_at DESC);
CREATE INDEX idx_fleet_session_risk_scope ON fleet_partner_session_risk_records (organization_id, risk_level, assessed_at DESC);
CREATE TRIGGER trg_fleet_session_risk_append_only BEFORE UPDATE OR DELETE ON fleet_partner_session_risk_records
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();
