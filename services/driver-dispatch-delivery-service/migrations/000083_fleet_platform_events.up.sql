-- X4 (Fleet gap 60-2): availability/verification changes of riders linked to
-- a Fleet organization, appended in the changing transaction and relayed to
-- Fleet's /internal/fleet-partner/v1/platform-events (shared/go/fleetevents).
CREATE TABLE IF NOT EXISTS dispatch_fleet_platform_outbox (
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
CREATE INDEX IF NOT EXISTS dispatch_fleet_platform_outbox_due_idx
    ON dispatch_fleet_platform_outbox (status, available_at) WHERE status = 'PENDING';

CREATE TABLE IF NOT EXISTS dispatch_fleet_platform_event_versions (
    organization_id   text NOT NULL,
    event_type        text NOT NULL,
    subject_reference text NOT NULL,
    source_version    bigint NOT NULL CHECK (source_version > 0),
    last_state        text NOT NULL DEFAULT '',
    updated_at        timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (organization_id, event_type, subject_reference)
);
