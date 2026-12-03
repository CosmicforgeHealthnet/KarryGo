-- W8 (Fleet gap 60-2): support.case.changed toward fleet-partner-service.
--
-- Every committed change to a complaint that carries an organization's
-- context appends one row per (complaint, admin_version) to this outbox in
-- the same transaction, so "the case changed" and "Fleet will be told" commit
-- together. The relay (SUPPORT_DISPUTE_FLEET_CASE_EVENTS_ENABLED) delivers
-- each payload to Fleet's POST /internal/fleet-partner/v1/support/events.
-- The shape is the shared/go/outbox table contract. Re-runnable: the runner
-- applies every file on every start.
CREATE TABLE IF NOT EXISTS support_fleet_case_outbox (
    id                  text PRIMARY KEY,
    event_type          text NOT NULL,
    schema_version      int  NOT NULL CHECK (schema_version > 0),
    aggregate_type      text NOT NULL,
    aggregate_id        text NOT NULL,
    payload             jsonb NOT NULL,
    status              text NOT NULL DEFAULT 'PENDING'
                            CHECK (status IN ('PENDING', 'PUBLISHED', 'DEAD_LETTERED')),
    available_at        timestamptz NOT NULL DEFAULT now(),
    attempts            int NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    lease_owner         text,
    lease_expires_at    timestamptz,
    created_at          timestamptz NOT NULL DEFAULT now(),
    published_at        timestamptz,
    last_error_redacted text NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS support_fleet_case_outbox_due_idx
    ON support_fleet_case_outbox (status, available_at) WHERE status = 'PENDING';

-- Deferred to commit so it reads the case's final state for the transaction.
-- The payload is exactly the body Fleet's support-event route binds; only
-- classification fields travel (no description, no complainant contact).
CREATE OR REPLACE FUNCTION support_emit_fleet_case_event() RETURNS trigger
LANGUAGE plpgsql AS $fn$
DECLARE c complaints%ROWTYPE;
BEGIN
    SELECT * INTO c FROM complaints WHERE id = NEW.id;
    IF NOT FOUND OR c.organization_reference IS NULL OR btrim(c.organization_reference) = '' THEN
        RETURN NULL;
    END IF;
    INSERT INTO support_fleet_case_outbox (id, event_type, schema_version, aggregate_type, aggregate_id, payload)
    VALUES ('sfc_' || c.id::text || '_' || c.admin_version::text, 'support.case.changed', 1, 'support_case', c.id::text,
        jsonb_build_object(
            'eventId', 'sfc_' || c.id::text || '_' || c.admin_version::text,
            'organizationId', c.organization_reference,
            'caseId', c.id::text,
            'eventType', 'support.case.changed',
            'status', upper(c.status::text),
            'priority', upper(coalesce(c.priority, '')),
            'ownerReference', coalesce(c.assigned_to, ''),
            'sourceVersion', c.admin_version,
            'safePayload', jsonb_build_object(
                'serviceType', c.service_type::text,
                'category', c.category,
                'updatedAt', to_char(c.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'))))
    ON CONFLICT (id) DO NOTHING;
    RETURN NULL;
END $fn$;

SELECT support_admin_ddl_if(support_admin_lacks_trigger('complaints', 'support_fleet_case_event_emit'),
    'CREATE CONSTRAINT TRIGGER support_fleet_case_event_emit AFTER INSERT OR UPDATE ON complaints
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION support_emit_fleet_case_event()');
