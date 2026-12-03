-- Fleet Section 61 curated events (W8, gap 60-1). Analytics keeps every
-- delivered Fleet event once (eventId primary key), with the payload dropped
-- for confidential, restricted and personal events (fleetevents.RedactSensitive)
-- and the actor id removed. This is the generic inbox shape. One row per Fleet event this service
-- received and processed; the primary key is Fleet's eventId, so a
-- redelivery is answered as a duplicate without being applied twice. The
-- stored envelope and outcome are the audit copy of what Fleet said and what
-- this service did with it. Shape fixed by shared/go/fleetevents.Inbox.
CREATE TABLE IF NOT EXISTS analytics_fleet_events (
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

CREATE INDEX IF NOT EXISTS analytics_fleet_events_aggregate_idx
    ON analytics_fleet_events (aggregate_type, aggregate_id, aggregate_version);

CREATE INDEX IF NOT EXISTS analytics_fleet_events_type_time_idx
    ON analytics_fleet_events (event_type, occurred_at);
CREATE INDEX IF NOT EXISTS analytics_fleet_events_org_time_idx
    ON analytics_fleet_events (organization_id, occurred_at);
