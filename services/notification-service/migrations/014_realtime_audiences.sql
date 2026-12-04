-- X4 (Fleet gap 60-8, spec Section 60 "register realtime audience"): an
-- internal service registers a named realtime audience (for example the
-- operations staff of one Fleet organization) with its members, keeps it in
-- step, removes it, and publishes to it over the existing websocket hub.
-- Re-runnable: the runner applies every file on start.
CREATE TABLE IF NOT EXISTS notification_realtime_audiences (
    id              text PRIMARY KEY,
    source_service  text NOT NULL,
    audience_key    text NOT NULL,
    audience_type   text NOT NULL,
    organization_id text NOT NULL DEFAULT '',
    status          text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REMOVED')),
    members_hash    text NOT NULL DEFAULT '',
    version         bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    removed_at      timestamptz,
    UNIQUE (source_service, audience_key)
);

CREATE TABLE IF NOT EXISTS notification_realtime_audience_members (
    audience_id    text NOT NULL REFERENCES notification_realtime_audiences (id) ON DELETE CASCADE,
    recipient_type text NOT NULL,
    recipient_id   text NOT NULL,
    PRIMARY KEY (audience_id, recipient_type, recipient_id)
);

-- One row per publish idempotency key per caller: a retried publish is
-- answered from here and never re-sent to the sockets.
CREATE TABLE IF NOT EXISTS notification_realtime_audience_publications (
    source_service  text NOT NULL,
    idempotency_key text NOT NULL,
    audience_id     text NOT NULL REFERENCES notification_realtime_audiences (id) ON DELETE CASCADE,
    event_type      text NOT NULL,
    recipient_count int  NOT NULL CHECK (recipient_count >= 0),
    published_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (source_service, idempotency_key)
);
