-- Taxi Goods commerce delivery executor (Section 12, WAL-022).
--
-- Wallet keeps the direct provider payout for a platform Commerce delivery
-- closed until the execution authority says who executed it: an independent
-- provider (paid directly by the delivery release) or an organization-managed
-- one (settled through Fleet, never paid directly).
--
-- A Taxi Goods mission had no execution binding, so its release was refused
-- with "Delivery executor is not yet known" forever. These columns record the
-- executor of the COMPLETED mission once, the first time it is resolved, and
-- are never changed after that: every settlement retry then tells Wallet the
-- same thing. NULL means not yet resolved; the settlement worker defers
-- rather than assuming independent.
ALTER TABLE taxi_goods_missions
    ADD COLUMN IF NOT EXISTS executor_mode            TEXT,
    ADD COLUMN IF NOT EXISTS executor_provider_id     TEXT,
    ADD COLUMN IF NOT EXISTS executor_organization_id TEXT,
    ADD COLUMN IF NOT EXISTS executor_membership_id   TEXT,
    ADD COLUMN IF NOT EXISTS executor_recorded_at     TIMESTAMPTZ;

ALTER TABLE taxi_goods_missions DROP CONSTRAINT IF EXISTS chk_taxi_goods_executor;
ALTER TABLE taxi_goods_missions
    ADD CONSTRAINT chk_taxi_goods_executor CHECK (
        executor_mode IS NULL
        OR (executor_mode = 'INDEPENDENT'
            AND executor_provider_id IS NOT NULL AND executor_provider_id <> ''
            AND executor_organization_id IS NULL AND executor_membership_id IS NULL)
        OR (executor_mode = 'ORGANIZATION_MANAGED'
            AND executor_provider_id IS NOT NULL AND executor_provider_id <> ''
            AND executor_organization_id IS NOT NULL AND executor_organization_id <> ''
            AND executor_membership_id IS NOT NULL AND executor_membership_id <> '')
    );
