-- Notification keeps an audit copy of each Fleet event (payload redacted for
-- sensitive classes). Re-runnable: the runner applies every file on start.
-- Fleet Section 61 event inbox (W8). One row per Fleet event this service
-- received and processed; the primary key is Fleet's eventId, so a
-- redelivery is answered as a duplicate without being applied twice. The
-- stored envelope and outcome are the audit copy of what Fleet said and what
-- this service did with it. Shape fixed by shared/go/fleetevents.Inbox.
CREATE TABLE IF NOT EXISTS notification_fleet_event_inbox (
    event_id          text PRIMARY KEY,
    event_type        text NOT NULL,
    schema_version    int  NOT NULL CHECK (schema_version > 0),
    organization_id   text NOT NULL DEFAULT '',
    aggregate_type    text NOT NULL,
    aggregate_id      text NOT NULL,
    aggregate_version bigint NOT NULL CHECK (aggregate_version > 0),
    data_hash         text NOT NULL,
    outcome           text NOT NULL,
    backfill          boolean NOT NULL DEFAULT false,
    occurred_at       timestamptz NOT NULL,
    received_at       timestamptz NOT NULL DEFAULT now(),
    envelope          jsonb NOT NULL
);

CREATE INDEX IF NOT EXISTS notification_fleet_event_inbox_aggregate_idx
    ON notification_fleet_event_inbox (aggregate_type, aggregate_id, aggregate_version);
