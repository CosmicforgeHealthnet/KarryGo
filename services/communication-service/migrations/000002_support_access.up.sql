-- Karryam Support in chats. Support reads a chat's history through the
-- Karryam system account (CF Meet shows a late joiner nothing from before
-- they joined), and may join an open chat to talk with its participants.
-- A join is temporary: it lapses at expires_at unless support leaves first,
-- so a forgotten join never leaves support in a chat. Every lookup, read,
-- join and leave is also written to comm_access_log.

CREATE TABLE IF NOT EXISTS comm_support_members (
    thread_id     uuid NOT NULL REFERENCES comm_threads (id) ON DELETE CASCADE,
    -- The support agent (an HQ staff subject) behind the join.
    agent_id      text NOT NULL,
    display_name  text NOT NULL,
    -- The support case the join is for; required, so every join is
    -- explainable later.
    case_ref      text NOT NULL,
    joined_at     timestamptz NOT NULL DEFAULT now(),
    expires_at    timestamptz NOT NULL,
    left_at       timestamptz,
    PRIMARY KEY (thread_id, agent_id),
    CHECK (expires_at > joined_at)
);
CREATE INDEX IF NOT EXISTS comm_support_members_live_idx ON comm_support_members (expires_at) WHERE left_at IS NULL;
