-- communication-service foundation. This database holds links and rules only:
-- which Karryam account is which CF Meet user, which order is which CF Meet
-- conversation, and who may be in it. Messages, attachments and calls live in
-- CF Meet; nothing here stores message content, phone numbers or emails.

-- One row per received event; see internal/events.
CREATE TABLE IF NOT EXISTS communication_inbox (
    event_id      text PRIMARY KEY,
    event_type    text NOT NULL,
    producer      text NOT NULL,
    payload_hash  text NOT NULL,
    status        text NOT NULL CHECK (status IN ('PROCESSING', 'PROCESSED', 'REJECTED', 'FAILED')),
    error_code    text,
    received_at   timestamptz NOT NULL DEFAULT now(),
    processed_at  timestamptz
);

CREATE TABLE IF NOT EXISTS communication_service_nonces (
    caller      text NOT NULL,
    nonce       text NOT NULL,
    expires_at  timestamptz NOT NULL,
    PRIMARY KEY (caller, nonce)
);
CREATE INDEX IF NOT EXISTS communication_service_nonces_expiry_idx ON communication_service_nonces (expires_at);

-- A Karryam account's CF Meet user. Created lazily, the first time the account
-- is in a thread or asks for a session.
CREATE TABLE IF NOT EXISTS comm_identities (
    actor_type      text NOT NULL,
    actor_id        text NOT NULL,
    display_name    text NOT NULL,
    cfmeet_user_id  uuid UNIQUE,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (actor_type, actor_id)
);

-- The desired state of one conversation. Event handling only ever changes
-- this desired state; the sync worker makes CF Meet match it, so a CF Meet
-- outage delays a change but never loses or reorders it.
CREATE TABLE IF NOT EXISTS comm_threads (
    id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    producer                text NOT NULL,
    kind                    text NOT NULL,
    source_ref              text NOT NULL,
    title                   text NOT NULL DEFAULT '',
    state                   text NOT NULL CHECK (state IN ('OPEN', 'CLOSED', 'PURGED')),
    close_reason            text CHECK (close_reason IN ('COMPLETED', 'CANCELLED', 'ENDED')),
    closed_at               timestamptz,
    -- Participants can read a closed thread until view_until; CF Meet keeps
    -- its content until purge_after, then it is deleted unless legal_hold.
    view_until              timestamptz,
    purge_after             timestamptz,
    legal_hold              boolean NOT NULL DEFAULT false,
    -- Set once view_until has passed and participants are to be removed.
    view_expired            boolean NOT NULL DEFAULT false,
    -- Highest outbox AggregateVersion applied; older events are ignored.
    last_source_version     bigint NOT NULL DEFAULT 0,
    cfmeet_conversation_id  uuid UNIQUE,
    -- Every change bumps desired_generation; the sync worker records the
    -- generation it made CF Meet match. A change that lands while a sync is
    -- running leaves desired ahead of synced, so it is never lost.
    desired_generation      bigint NOT NULL DEFAULT 1,
    synced_generation       bigint NOT NULL DEFAULT 0,
    sync_attempts           integer NOT NULL DEFAULT 0,
    next_sync_at            timestamptz NOT NULL DEFAULT now(),
    last_sync_error         text,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now(),
    UNIQUE (producer, kind, source_ref),
    CHECK ((state = 'OPEN') = (closed_at IS NULL)),
    CHECK (state = 'OPEN' OR (close_reason IS NOT NULL AND view_until IS NOT NULL AND purge_after IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS comm_threads_sync_idx ON comm_threads (next_sync_at) WHERE desired_generation > synced_generation;
CREATE INDEX IF NOT EXISTS comm_threads_view_idx ON comm_threads (view_until) WHERE state = 'CLOSED' AND NOT view_expired;
CREATE INDEX IF NOT EXISTS comm_threads_purge_idx ON comm_threads (purge_after) WHERE state = 'CLOSED' AND NOT legal_hold;

-- Everyone who is or was in a thread. A replaced participant is REMOVED, not
-- deleted, so support can still see who handled the order.
CREATE TABLE IF NOT EXISTS comm_thread_members (
    thread_id     uuid NOT NULL REFERENCES comm_threads (id) ON DELETE CASCADE,
    slot          text NOT NULL,
    actor_type    text NOT NULL,
    actor_id      text NOT NULL,
    display_name  text NOT NULL,
    state         text NOT NULL CHECK (state IN ('ACTIVE', 'REMOVED')),
    added_at      timestamptz NOT NULL DEFAULT now(),
    removed_at    timestamptz,
    PRIMARY KEY (thread_id, actor_type, actor_id),
    FOREIGN KEY (actor_type, actor_id) REFERENCES comm_identities (actor_type, actor_id),
    CHECK ((state = 'ACTIVE') = (removed_at IS NULL))
);
-- One holder per slot at a time.
CREATE UNIQUE INDEX IF NOT EXISTS comm_thread_members_slot_idx ON comm_thread_members (thread_id, slot) WHERE state = 'ACTIVE';
CREATE INDEX IF NOT EXISTS comm_thread_members_actor_idx ON comm_thread_members (actor_type, actor_id, state);

-- Calls placed through a thread, so closing it can end them.
CREATE TABLE IF NOT EXISTS comm_calls (
    cfmeet_call_id     uuid PRIMARY KEY,
    thread_id          uuid NOT NULL REFERENCES comm_threads (id) ON DELETE CASCADE,
    caller_actor_type  text NOT NULL,
    caller_actor_id    text NOT NULL,
    callee_actor_type  text NOT NULL,
    callee_actor_id    text NOT NULL,
    state              text NOT NULL CHECK (state IN ('ACTIVE', 'ENDED')),
    created_at         timestamptz NOT NULL DEFAULT now(),
    ended_at           timestamptz
);
CREATE INDEX IF NOT EXISTS comm_calls_active_idx ON comm_calls (thread_id) WHERE state = 'ACTIVE';

-- Who used chat, when and why: sessions issued, calls placed and every support
-- access. Append-only; see the trigger below.
CREATE TABLE IF NOT EXISTS comm_access_log (
    id             bigserial PRIMARY KEY,
    occurred_at    timestamptz NOT NULL DEFAULT now(),
    caller         text NOT NULL,
    action         text NOT NULL,
    actor_type     text NOT NULL,
    actor_id       text NOT NULL,
    -- The person behind a shared account, such as the staff member using a
    -- branch's chat.
    operator_ref   text NOT NULL DEFAULT '',
    thread_id      uuid,
    detail         jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX IF NOT EXISTS comm_access_log_thread_idx ON comm_access_log (thread_id, occurred_at);
CREATE INDEX IF NOT EXISTS comm_access_log_actor_idx ON comm_access_log (actor_type, actor_id, occurred_at);

CREATE OR REPLACE FUNCTION comm_access_log_append_only() RETURNS trigger AS $$
BEGIN
    RAISE EXCEPTION 'comm_access_log is append-only';
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS comm_access_log_no_change ON comm_access_log;
CREATE TRIGGER comm_access_log_no_change BEFORE UPDATE OR DELETE ON comm_access_log
    FOR EACH ROW EXECUTE FUNCTION comm_access_log_append_only();
