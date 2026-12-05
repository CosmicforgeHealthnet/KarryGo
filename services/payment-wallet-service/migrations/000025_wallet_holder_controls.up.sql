-- HQ control of individual customer and provider wallets.
--
-- wallet_holders is one row per customer or provider that owns a legacy wallet
-- account: its administrative standing, restriction and version. Wallet's own
-- spend and withdrawal paths read it; Centralized Admin changes it only
-- through the owner command contract (RESTRICT_WALLET, UNRESTRICT_WALLET).
-- wallet_adjustments records every balanced HQ adjustment journal
-- (ADJUST_WALLET) against the platform adjustment account. Provider PIN
-- resets (RESET_TRANSACTION_PIN) clear the PIN in place and bump its version.
--
-- Every statement is idempotent: the integration suite replays this file to
-- restore the adjustment approval policy after truncating finance tables.
CREATE TABLE IF NOT EXISTS wallet_holders (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_type      text NOT NULL CHECK (owner_type IN ('customer', 'provider')),
    owner_id        text NOT NULL,
    status          text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'RESTRICTED')),
    restriction     text CHECK (restriction IN ('SPEND_BLOCKED', 'WITHDRAWALS_BLOCKED', 'ALL_BLOCKED')),
    admin_version   bigint NOT NULL DEFAULT 1 CHECK (admin_version > 0),
    reason_code     text,
    changed_by      text,
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (owner_type, owner_id),
    CHECK ((status = 'RESTRICTED') = (restriction IS NOT NULL))
);

INSERT INTO wallet_holders (owner_type, owner_id, created_at, updated_at)
SELECT owner_type, owner_id, min(created_at), min(created_at)
FROM wallet_accounts
WHERE owner_type IN ('customer', 'provider')
GROUP BY owner_type, owner_id
ON CONFLICT (owner_type, owner_id) DO NOTHING;

CREATE OR REPLACE FUNCTION wallet_holder_on_account() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.owner_type IN ('customer', 'provider') THEN
        INSERT INTO wallet_holders (owner_type, owner_id) VALUES (NEW.owner_type, NEW.owner_id)
        ON CONFLICT (owner_type, owner_id) DO NOTHING;
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS wallet_holder_on_account ON wallet_accounts;
CREATE TRIGGER wallet_holder_on_account AFTER INSERT ON wallet_accounts
    FOR EACH ROW EXECUTE FUNCTION wallet_holder_on_account();

CREATE TABLE IF NOT EXISTS wallet_holder_history (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    holder_id      uuid NOT NULL REFERENCES wallet_holders (id),
    action         text NOT NULL,
    prior_state    text NOT NULL,
    resulting_state text NOT NULL,
    restriction    text,
    staff_ref      text NOT NULL,
    approver_ref   text,
    reason_code    text NOT NULL,
    operation_id   uuid NOT NULL,
    created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS wallet_holder_history_holder ON wallet_holder_history (holder_id, created_at DESC);
DROP TRIGGER IF EXISTS wallet_holder_history_immutable ON wallet_holder_history;
CREATE TRIGGER wallet_holder_history_immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON wallet_holder_history
    FOR EACH STATEMENT EXECUTE FUNCTION reject_wallet_admin_immutable();

CREATE TABLE IF NOT EXISTS wallet_adjustments (
    id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    holder_id             uuid NOT NULL REFERENCES wallet_holders (id),
    owner_type            text NOT NULL,
    owner_id              text NOT NULL,
    account_type          text NOT NULL,
    direction             text NOT NULL CHECK (direction IN ('CREDIT', 'DEBIT')),
    amount_kobo           bigint NOT NULL CHECK (amount_kobo > 0),
    currency              text NOT NULL,
    reason_code           text NOT NULL,
    note                  text,
    -- Posted in the same transaction; deliberately not a foreign key so ledger
    -- maintenance never cascades into this append-only evidence.
    ledger_transaction_id uuid NOT NULL,
    approval_policy_id    text NOT NULL,
    idempotency_key       text NOT NULL UNIQUE,
    operation_id          uuid NOT NULL UNIQUE,
    staff_ref             text NOT NULL,
    approval_id           uuid NOT NULL,
    approver_ref          text NOT NULL,
    created_at            timestamptz NOT NULL DEFAULT now(),
    CHECK (approver_ref <> staff_ref)
);
CREATE INDEX IF NOT EXISTS wallet_adjustments_holder ON wallet_adjustments (holder_id, created_at DESC);
DROP TRIGGER IF EXISTS wallet_adjustments_immutable ON wallet_adjustments;
CREATE TRIGGER wallet_adjustments_immutable BEFORE UPDATE OR DELETE OR TRUNCATE ON wallet_adjustments
    FOR EACH STATEMENT EXECUTE FUNCTION reject_wallet_admin_immutable();

-- PIN resets keep the row (and its version) and clear the hash; an empty hash
-- means "not set" to every PIN usecase.
ALTER TABLE provider_transaction_pins ADD COLUMN IF NOT EXISTS admin_version bigint NOT NULL DEFAULT 1 CHECK (admin_version > 0);
ALTER TABLE provider_transaction_pins ADD COLUMN IF NOT EXISTS reset_at timestamptz;
ALTER TABLE provider_transaction_pins ADD COLUMN IF NOT EXISTS reset_by text;

-- An adjustment may take a balance below zero only when its governing
-- approval policy says so. The platform default does not.
ALTER TABLE finance_approval_policies ADD COLUMN IF NOT EXISTS allow_negative_balance boolean NOT NULL DEFAULT false;
INSERT INTO finance_approval_policies
    (id, scope_id, operation, minimum_approvals, self_approval_allowed, policy_version)
VALUES
    ('fapp_platform_wallet_adjustment_v1', 'PLATFORM', 'WALLET_ADJUSTMENT_APPROVAL', 1, false, 1)
ON CONFLICT (scope_id, operation, policy_version) DO NOTHING;
