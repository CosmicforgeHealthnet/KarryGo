-- W3 / spec 57.7: organization_wallet_projections and
-- provider_subwallet_projections.
--
-- One balance row per organization wallet and per provider sub-wallet,
-- holding what payment-wallet-service last reported. The wallet projection
-- refresh worker maintains them; payment-wallet-service stays the only
-- authority for money. A NULL balance means the authority did not report
-- one, and is never shown as zero.
CREATE TABLE IF NOT EXISTS fleet_partner_organization_wallet_projections (
    organization_id    text PRIMARY KEY REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    wallet_account_id  text NOT NULL,
    available_minor    bigint,
    pending_minor      bigint,
    currency           text CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
    source_version     bigint NOT NULL DEFAULT 0 CHECK (source_version >= 0),
    last_event_id      text,
    last_reconciled_at timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS fleet_partner_provider_subwallet_projections (
    membership_id      text PRIMARY KEY REFERENCES fleet_partner_organization_provider_memberships (id) ON DELETE RESTRICT,
    organization_id    text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    wallet_account_id  text NOT NULL,
    available_minor    bigint,
    pending_minor      bigint,
    currency           text CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
    source_version     bigint NOT NULL DEFAULT 0 CHECK (source_version >= 0),
    last_event_id      text,
    last_reconciled_at timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_fleet_subwallet_projections_org
    ON fleet_partner_provider_subwallet_projections (organization_id);
