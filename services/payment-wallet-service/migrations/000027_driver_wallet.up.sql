-- One combined wallet per driver.
--
-- A driver who works in several modes (taxi, bike delivery, haulage) has one
-- driver account in driver-service. Each link between that driver and a mode
-- account arrives here as identity.driver.linked.v1 and is recorded below.
--
-- From then on every ledger write addressed to the mode account
-- ("taxi:<id>", "dispatch:<id>", "truck_provider:<id>") lands in the driver's
-- wallet ("driver:<id>"), so callers keep sending the identifiers they always
-- have. The balances the mode account already held are moved across with
-- balanced ledger transfers; nothing in the ledger is edited or deleted.
--
-- A link is permanent: rows are never updated or removed.
CREATE TABLE IF NOT EXISTS provider_identity_aliases (
    provider_type   text NOT NULL CHECK (provider_type IN ('taxi', 'dispatch', 'truck_provider')),
    provider_id     text NOT NULL CHECK (provider_id <> '' AND position(':' IN provider_id) = 0),
    owner_id        text GENERATED ALWAYS AS (provider_type || ':' || provider_id) STORED,
    driver_id       text NOT NULL CHECK (driver_id <> '' AND position(':' IN driver_id) = 0),
    service_line    text NOT NULL DEFAULT '',
    source_event_id text NOT NULL DEFAULT '',
    linked_at       timestamptz NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (provider_type, provider_id),
    UNIQUE (owner_id)
);

CREATE INDEX IF NOT EXISTS idx_provider_identity_aliases_driver
    ON provider_identity_aliases (driver_id, linked_at);

CREATE OR REPLACE FUNCTION reject_provider_identity_alias_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'A driver wallet link is permanent and cannot be changed or removed';
END $$;
DROP TRIGGER IF EXISTS provider_identity_aliases_immutable ON provider_identity_aliases;
CREATE TRIGGER provider_identity_aliases_immutable BEFORE UPDATE OR DELETE ON provider_identity_aliases
    FOR EACH ROW EXECUTE FUNCTION reject_provider_identity_alias_change();

-- When a PIN was last chosen, as opposed to when the row last changed (a
-- wrong attempt also touches updated_at). Combining wallets keeps the PIN the
-- driver chose most recently.
ALTER TABLE provider_transaction_pins ADD COLUMN IF NOT EXISTS pin_set_at timestamptz;
UPDATE provider_transaction_pins SET pin_set_at = updated_at WHERE pin_set_at IS NULL AND pin_hash <> '';
