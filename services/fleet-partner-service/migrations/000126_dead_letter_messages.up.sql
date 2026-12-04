-- W3 / spec 57.7: dead_letter_messages.
--
-- One generic register of everything that has been dead-lettered: durable
-- jobs, outbox events, inbox events and webhook deliveries. Rows are written
-- by triggers on those tables the moment a row enters its dead-letter state,
-- so every dead-lettering path (worker, relay, consumer, operator) is
-- covered without each one having to remember. A replay that takes the row
-- out of its dead-letter state resolves the entry automatically; an operator
-- resolves anything else through the internal operations API with a note.
-- payload_redacted holds identifiers only (types, ids, hashes): never the
-- payload itself, which may carry personal data.
CREATE TABLE IF NOT EXISTS fleet_partner_dead_letter_messages (
    id               text PRIMARY KEY,
    source_type      text NOT NULL CHECK (source_type IN ('JOB', 'OUTBOX', 'INBOX', 'WEBHOOK_DELIVERY')),
    source_id        text NOT NULL,
    organization_id  text,
    category         text NOT NULL,
    payload_redacted jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(payload_redacted) = 'object'),
    error_code       text NOT NULL DEFAULT '',
    attempts         integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    first_failed_at  timestamptz NOT NULL DEFAULT now(),
    last_failed_at   timestamptz NOT NULL DEFAULT now(),
    resolved_at      timestamptz,
    resolved_by      text NOT NULL DEFAULT '',
    resolution_note  text NOT NULL DEFAULT '',
    CHECK ((resolved_at IS NULL) = (resolution_note = ''))
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_dead_letter_open
    ON fleet_partner_dead_letter_messages (source_type, source_id) WHERE resolved_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_fleet_dead_letter_queue
    ON fleet_partner_dead_letter_messages (resolved_at, last_failed_at DESC);
CREATE INDEX IF NOT EXISTS idx_fleet_dead_letter_org
    ON fleet_partner_dead_letter_messages (organization_id, last_failed_at DESC);

-- TG_ARGV[0]: source type; TG_ARGV[1]: the source table's dead-letter status.
CREATE OR REPLACE FUNCTION fleet_partner_track_dead_letter() RETURNS trigger AS $$
DECLARE
    rec       jsonb := to_jsonb(NEW);
    dead      text := TG_ARGV[1];
    was_dead  boolean := TG_OP = 'UPDATE' AND to_jsonb(OLD)->>'status' = TG_ARGV[1];
    src_id    text;
    category  text;
    err       text;
    tries     integer;
    payload   jsonb;
BEGIN
    -- Most writes neither enter nor leave the dead-letter state.
    IF NOT ((rec->>'status' = dead AND NOT was_dead) OR (was_dead AND rec->>'status' IS DISTINCT FROM dead)) THEN
        RETURN NEW;
    END IF;
    IF TG_ARGV[0] = 'INBOX' THEN
        src_id := (rec->>'consumer_name') || ':' || (rec->>'event_id');
        category := rec->>'consumer_name';
        err := COALESCE(rec->>'error_code', '');
        tries := 1;
        payload := jsonb_build_object('consumerName', rec->>'consumer_name', 'eventId', rec->>'event_id',
            'eventType', rec->>'event_type', 'payloadHash', rec->>'payload_hash');
    ELSIF TG_ARGV[0] = 'JOB' THEN
        src_id := rec->>'id';
        category := rec->>'job_type';
        err := COALESCE(rec->>'last_error_redacted', '');
        tries := COALESCE((rec->>'attempts')::integer, 0);
        payload := jsonb_build_object('jobType', rec->>'job_type', 'dedupeKey', rec->>'dedupe_key',
            'maxAttempts', rec->'max_attempts');
    ELSIF TG_ARGV[0] = 'OUTBOX' THEN
        src_id := rec->>'id';
        category := rec->>'event_type';
        err := COALESCE(rec->>'last_error_redacted', '');
        tries := COALESCE((rec->>'attempts')::integer, 0);
        payload := jsonb_build_object('eventType', rec->>'event_type', 'aggregateType', rec->>'aggregate_type',
            'aggregateId', rec->>'aggregate_id', 'schemaVersion', rec->'schema_version');
    ELSE
        src_id := rec->>'id';
        category := rec->>'event_type';
        err := COALESCE(rec->>'error_code', rec->>'error_class', '');
        tries := COALESCE((rec->>'attempt_no')::integer, 0);
        payload := jsonb_build_object('subscriptionId', rec->>'subscription_id', 'sourceEventId', rec->>'source_event_id',
            'eventType', rec->>'event_type', 'responseStatus', rec->'response_status');
    END IF;

    IF rec->>'status' = dead AND NOT was_dead THEN
        INSERT INTO fleet_partner_dead_letter_messages
            (id, source_type, source_id, organization_id, category, payload_redacted, error_code, attempts)
        VALUES ('dlq_' || md5(TG_ARGV[0] || ':' || src_id || ':' || clock_timestamp()::text),
                TG_ARGV[0], src_id, rec->>'organization_id', COALESCE(category, ''), payload, left(err, 200), GREATEST(tries, 0))
        ON CONFLICT (source_type, source_id) WHERE resolved_at IS NULL DO UPDATE
            SET last_failed_at = now(), error_code = EXCLUDED.error_code, attempts = EXCLUDED.attempts;
    -- (Statement kept on the ELSIF line: it runs per replayed row inside the
    -- trigger, it is not a migration-time data rewrite.)
    ELSIF was_dead AND rec->>'status' IS DISTINCT FROM dead THEN UPDATE fleet_partner_dead_letter_messages
        SET resolved_at = now(), resolved_by = 'system', resolution_note = 'Replayed: left dead-letter state as ' || COALESCE(rec->>'status', 'unknown')
        WHERE source_type = TG_ARGV[0] AND source_id = src_id AND resolved_at IS NULL;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_fleet_jobs_dead_letter ON fleet_partner_jobs;
CREATE TRIGGER trg_fleet_jobs_dead_letter AFTER INSERT OR UPDATE OF status ON fleet_partner_jobs
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_track_dead_letter('JOB', 'DEAD_LETTERED');
DROP TRIGGER IF EXISTS trg_fleet_outbox_dead_letter ON fleet_partner_outbox;
CREATE TRIGGER trg_fleet_outbox_dead_letter AFTER INSERT OR UPDATE OF status ON fleet_partner_outbox
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_track_dead_letter('OUTBOX', 'DEAD_LETTERED');
DROP TRIGGER IF EXISTS trg_fleet_inbox_dead_letter ON fleet_partner_inbox;
CREATE TRIGGER trg_fleet_inbox_dead_letter AFTER INSERT OR UPDATE OF status ON fleet_partner_inbox
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_track_dead_letter('INBOX', 'FAILED');
DROP TRIGGER IF EXISTS trg_fleet_webhook_dead_letter ON fleet_partner_webhook_deliveries;
CREATE TRIGGER trg_fleet_webhook_dead_letter AFTER INSERT OR UPDATE OF status ON fleet_partner_webhook_deliveries
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_track_dead_letter('WEBHOOK_DELIVERY', 'DEAD_LETTERED');

-- Already dead-lettered records enter the register as open entries.
INSERT INTO fleet_partner_dead_letter_messages (id, source_type, source_id, organization_id, category, payload_redacted, error_code, attempts, first_failed_at, last_failed_at)
SELECT 'dlq_' || md5('JOB:' || id), 'JOB', id, organization_id, job_type,
       jsonb_build_object('jobType', job_type, 'dedupeKey', dedupe_key, 'maxAttempts', max_attempts),
       left(COALESCE(last_error_redacted, ''), 200), attempts, COALESCE(completed_at, created_at), COALESCE(completed_at, created_at)
FROM fleet_partner_jobs WHERE status = 'DEAD_LETTERED'
ON CONFLICT DO NOTHING;
INSERT INTO fleet_partner_dead_letter_messages (id, source_type, source_id, organization_id, category, payload_redacted, error_code, attempts, first_failed_at, last_failed_at)
SELECT 'dlq_' || md5('OUTBOX:' || id), 'OUTBOX', id, organization_id, event_type,
       jsonb_build_object('eventType', event_type, 'aggregateType', aggregate_type, 'aggregateId', aggregate_id, 'schemaVersion', schema_version),
       left(COALESCE(last_error_redacted, ''), 200), attempts, created_at, created_at
FROM fleet_partner_outbox WHERE status = 'DEAD_LETTERED'
ON CONFLICT DO NOTHING;
INSERT INTO fleet_partner_dead_letter_messages (id, source_type, source_id, organization_id, category, payload_redacted, error_code, attempts, first_failed_at, last_failed_at)
SELECT 'dlq_' || md5('INBOX:' || consumer_name || ':' || event_id), 'INBOX', consumer_name || ':' || event_id, NULL, consumer_name,
       jsonb_build_object('consumerName', consumer_name, 'eventId', event_id, 'eventType', event_type, 'payloadHash', payload_hash),
       left(COALESCE(error_code, ''), 200), 1, received_at, COALESCE(processed_at, received_at)
FROM fleet_partner_inbox WHERE status = 'FAILED'
ON CONFLICT DO NOTHING;
INSERT INTO fleet_partner_dead_letter_messages (id, source_type, source_id, organization_id, category, payload_redacted, error_code, attempts, first_failed_at, last_failed_at)
SELECT 'dlq_' || md5('WEBHOOK_DELIVERY:' || id), 'WEBHOOK_DELIVERY', id, organization_id, event_type,
       jsonb_build_object('subscriptionId', subscription_id, 'sourceEventId', source_event_id, 'eventType', event_type, 'responseStatus', response_status),
       left(COALESCE(error_code, error_class, ''), 200), attempt_no, created_at, updated_at
FROM fleet_partner_webhook_deliveries WHERE status = 'DEAD_LETTERED'
ON CONFLICT DO NOTHING;
