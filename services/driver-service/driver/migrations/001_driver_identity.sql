-- The driver account: one sign-in for a driver who works in one or more modes
-- (taxi, dispatch, hauling). Each mode keeps its own account and data; this
-- schema only records who the driver is and which mode account is theirs.
-- Lives in schema "driver" (the connection's search_path decides the schema).

CREATE TABLE IF NOT EXISTS drivers (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    phone       TEXT,
    email       TEXT,
    first_name  TEXT NOT NULL DEFAULT '',
    last_name   TEXT NOT NULL DEFAULT '',
    photo_url   TEXT NOT NULL DEFAULT '',
    status      TEXT NOT NULL DEFAULT 'active'
                    CHECK (status IN ('active', 'suspended', 'deleted')),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT drivers_identifier_present CHECK (phone IS NOT NULL OR email IS NOT NULL),
    CONSTRAINT drivers_email_lowercase CHECK (email IS NULL OR email = lower(email))
);
CREATE UNIQUE INDEX IF NOT EXISTS drivers_phone_key ON drivers (phone) WHERE phone IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS drivers_email_key ON drivers (email) WHERE email IS NOT NULL;

-- One-time sign-in codes. Only an HMAC of the code is stored, bound to the
-- challenge id and the identifier, so a row is useless without the secret.
CREATE TABLE IF NOT EXISTS driver_otp_challenges (
    id               UUID PRIMARY KEY,
    identifier_type  TEXT NOT NULL CHECK (identifier_type IN ('phone', 'email')),
    identifier       TEXT NOT NULL,
    otp_hash         TEXT NOT NULL,
    attempts         INT NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    expires_at       TIMESTAMPTZ NOT NULL,
    consumed_at      TIMESTAMPTZ,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS driver_otp_challenges_identifier_idx
    ON driver_otp_challenges (identifier_type, identifier, created_at DESC);

-- Refresh sessions. The refresh token is "<session id>.<secret>"; only an HMAC
-- of it is stored. Refreshing revokes the session and opens a new one.
CREATE TABLE IF NOT EXISTS driver_sessions (
    id                  UUID PRIMARY KEY,
    driver_id           UUID NOT NULL REFERENCES drivers (id) ON DELETE CASCADE,
    refresh_token_hash  TEXT NOT NULL,
    device_id           TEXT,
    user_agent          TEXT NOT NULL DEFAULT '',
    ip_address          TEXT NOT NULL DEFAULT '',
    expires_at          TIMESTAMPTZ NOT NULL,
    revoked_at          TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS driver_sessions_driver_idx ON driver_sessions (driver_id);

-- Which mode account belongs to which driver. A driver has at most one
-- account per mode, and a mode account belongs to at most one driver.
-- mode_provider_id is the account id in that mode's own tables
-- (taxi_providers.id, providers.id / dispatch_rider_identities.id,
-- truck_providers.id); there is no foreign key because each mode owns its
-- own schema.
CREATE TABLE IF NOT EXISTS driver_enrollments (
    driver_id         UUID NOT NULL REFERENCES drivers (id) ON DELETE CASCADE,
    service_line      TEXT NOT NULL CHECK (service_line IN ('taxi', 'dispatch', 'hauling')),
    mode_provider_id  UUID NOT NULL,
    linked_by         TEXT NOT NULL CHECK (linked_by IN ('sign_in', 'backfill', 'enrollment')),
    linked_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (driver_id, service_line),
    CONSTRAINT driver_enrollments_mode_account_key UNIQUE (service_line, mode_provider_id)
);

-- A link is never edited in place: a mode account that changed hands would
-- carry the old driver's money and history to the new one. Moving a link is an
-- operator action (delete, then link again), never an update.
CREATE OR REPLACE FUNCTION driver_enrollments_reject_update() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'driver_enrollments rows cannot be updated';
END;
$$;
DROP TRIGGER IF EXISTS driver_enrollments_no_update ON driver_enrollments;
CREATE TRIGGER driver_enrollments_no_update
    BEFORE UPDATE ON driver_enrollments
    FOR EACH ROW EXECUTE FUNCTION driver_enrollments_reject_update();

-- Links that could not be made automatically, for an operator to look at.
CREATE TABLE IF NOT EXISTS driver_link_conflicts (
    id                 BIGSERIAL PRIMARY KEY,
    driver_id          UUID NOT NULL,
    service_line       TEXT NOT NULL,
    mode_provider_id   UUID NOT NULL,
    held_by_driver_id  UUID,
    reason             TEXT NOT NULL CHECK (reason IN ('account_linked_to_other_driver', 'driver_has_other_account_in_mode')),
    source             TEXT NOT NULL CHECK (source IN ('sign_in', 'backfill', 'enrollment')),
    detected_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT driver_link_conflicts_once UNIQUE (driver_id, service_line, mode_provider_id, reason)
);

-- Transactional outbox (shared/go/outbox shape). identity.driver.linked.v1 is
-- written in the same transaction as each new link.
CREATE TABLE IF NOT EXISTS driver_outbox (
    id                  TEXT PRIMARY KEY,
    event_type          TEXT NOT NULL,
    schema_version      INT  NOT NULL CHECK (schema_version > 0),
    aggregate_type      TEXT NOT NULL,
    aggregate_id        TEXT NOT NULL,
    payload             JSONB NOT NULL,
    status              TEXT NOT NULL DEFAULT 'PENDING'
                            CHECK (status IN ('PENDING', 'PUBLISHED', 'DEAD_LETTERED')),
    available_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    attempts            INT NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    lease_owner         TEXT,
    lease_expires_at    TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    published_at        TIMESTAMPTZ,
    last_error_redacted TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS driver_outbox_due_idx ON driver_outbox (status, available_at) WHERE status = 'PENDING';
