-- When each driver's app was actually heard from.
--
-- provider_operational_state_history records what a driver chose (online,
-- offline, on a trip), not whether their phone was still there: a driver whose
-- app is killed stays AVAILABLE on purpose, so a late heartbeat can bring them
-- straight back. Online-time reporting therefore needs this second record.
-- One row is one unbroken run of heartbeats; a longer silence starts a new row.
CREATE TABLE IF NOT EXISTS provider_presence_windows (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    provider_id  UUID NOT NULL REFERENCES taxi_providers(id) ON DELETE CASCADE,
    started_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK (last_seen_at >= started_at)
);
CREATE INDEX IF NOT EXISTS provider_presence_windows_provider_idx
    ON provider_presence_windows (provider_id, last_seen_at DESC);
-- Answers "since when has presence been recorded at all".
CREATE INDEX IF NOT EXISTS provider_presence_windows_started_idx
    ON provider_presence_windows (started_at);
