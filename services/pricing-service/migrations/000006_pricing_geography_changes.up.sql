-- Geography change requests: how a pricing zone is created, redrawn, switched
-- on or off, or mapped to a consuming service's operating zone.
--
-- Geography decides where a rate applies, so a change goes through the same
-- discipline as a policy: a draft names exactly what will change (payload and
-- its canonical hash), is submitted for a four-eye decision in
-- pricing_approval_requests, and is applied once, in one transaction, by an
-- explicit activation. Centralized Admin (HQ) approvals arrive through the admin
-- bridge; pricing_reject_self_approval still refuses an approver who requested
-- the change.

ALTER TABLE pricing_approval_requests DROP CONSTRAINT IF EXISTS pricing_approval_requests_subject_type_check;
ALTER TABLE pricing_approval_requests ADD CONSTRAINT pricing_approval_requests_subject_type_check
    CHECK (subject_type IN ('POLICY_VERSION', 'ROLLBACK', 'ROLLOUT', 'MARKET_UNFREEZE', 'INDEX_BATCH', 'INDEX_OVERRIDE', 'GEOGRAPHY_CHANGE'));

CREATE TABLE IF NOT EXISTS pricing_geography_changes (
    id                  text PRIMARY KEY,
    kind                text NOT NULL CHECK (kind IN ('ZONE_CREATE', 'ZONE_SHAPE', 'ZONE_STATUS', 'ZONE_MAPPING')),
    market_id           text NOT NULL REFERENCES pricing_markets (id),
    -- The zone the change targets. NULL only for ZONE_CREATE, whose zone does
    -- not exist until the change is applied (result_ref then names it).
    zone_id             text REFERENCES pricing_zones (id),
    payload             jsonb NOT NULL,
    payload_hash        text NOT NULL CHECK (payload_hash ~ '^[0-9a-f]{64}$'),
    status              text NOT NULL DEFAULT 'DRAFT'
                            CHECK (status IN ('DRAFT', 'SUBMITTED', 'APPROVED', 'REJECTED', 'APPLIED')),
    version             bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_by          text NOT NULL CHECK (created_by <> ''),
    reason              text NOT NULL CHECK (reason <> ''),
    approval_request_id text REFERENCES pricing_approval_requests (id),
    result_ref          text,
    applied_by          text,
    applied_at          timestamptz,
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pricing_geography_change_zone_target
        CHECK ((kind = 'ZONE_CREATE') = (zone_id IS NULL)),
    CONSTRAINT pricing_geography_change_applied
        CHECK ((status = 'APPLIED') = (applied_at IS NOT NULL AND applied_by IS NOT NULL AND result_ref IS NOT NULL))
);

CREATE INDEX IF NOT EXISTS pricing_geography_changes_market_idx
    ON pricing_geography_changes (market_id, created_at DESC);
CREATE INDEX IF NOT EXISTS pricing_geography_changes_status_idx
    ON pricing_geography_changes (status, created_at);

-- What was proposed never changes; only the lifecycle moves forward, one legal
-- step at a time, and a change is never deleted.
CREATE OR REPLACE FUNCTION pricing_guard_geography_change() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'pricing geography changes are never deleted'
            USING ERRCODE = 'restrict_violation';
    END IF;
    IF NEW.id <> OLD.id OR NEW.kind <> OLD.kind OR NEW.market_id <> OLD.market_id
       OR NEW.zone_id IS DISTINCT FROM OLD.zone_id OR NEW.payload <> OLD.payload
       OR NEW.payload_hash <> OLD.payload_hash OR NEW.created_by <> OLD.created_by
       OR NEW.reason <> OLD.reason OR NEW.created_at <> OLD.created_at THEN
        RAISE EXCEPTION 'pricing geography change % is immutable once drafted', OLD.id
            USING ERRCODE = 'restrict_violation';
    END IF;
    IF OLD.status = NEW.status
       OR NOT ((OLD.status = 'DRAFT' AND NEW.status = 'SUBMITTED')
            OR (OLD.status = 'SUBMITTED' AND NEW.status IN ('APPROVED', 'REJECTED'))
            OR (OLD.status = 'APPROVED' AND NEW.status = 'APPLIED')) THEN
        RAISE EXCEPTION 'illegal geography change transition % -> %', OLD.status, NEW.status
            USING ERRCODE = 'restrict_violation';
    END IF;
    IF NEW.version <> OLD.version + 1 THEN
        RAISE EXCEPTION 'geography change version must advance by one'
            USING ERRCODE = 'restrict_violation';
    END IF;
    IF OLD.approval_request_id IS NOT NULL AND NEW.approval_request_id IS DISTINCT FROM OLD.approval_request_id THEN
        RAISE EXCEPTION 'geography change approval request cannot be replaced'
            USING ERRCODE = 'restrict_violation';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS pricing_geography_changes_guard ON pricing_geography_changes;
CREATE TRIGGER pricing_geography_changes_guard
    BEFORE UPDATE OR DELETE ON pricing_geography_changes
    FOR EACH ROW EXECUTE FUNCTION pricing_guard_geography_change();

-- The lifecycle as it happened: append-only.
CREATE TABLE IF NOT EXISTS pricing_geography_change_events (
    id           bigserial PRIMARY KEY,
    change_id    text NOT NULL REFERENCES pricing_geography_changes (id),
    action       text NOT NULL CHECK (action <> ''),
    from_status  text NOT NULL DEFAULT '',
    to_status    text NOT NULL CHECK (to_status <> ''),
    performed_by text NOT NULL CHECK (performed_by <> ''),
    reason       text NOT NULL DEFAULT '',
    hq_approval_id text NOT NULL DEFAULT '',
    occurred_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS pricing_geography_change_events_change_idx
    ON pricing_geography_change_events (change_id, occurred_at);

DROP TRIGGER IF EXISTS pricing_geography_change_events_append_only ON pricing_geography_change_events;
CREATE TRIGGER pricing_geography_change_events_append_only
    BEFORE UPDATE OR DELETE ON pricing_geography_change_events
    FOR EACH ROW EXECUTE FUNCTION pricing_reject_mutation();
