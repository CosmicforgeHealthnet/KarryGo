-- X4 (spec 57.2, gap 60-2; ADR-015 amended): the provider's own online
-- state as reported by its provider service through
-- provider.availability.changed. Written only by the platform-events ingest,
-- guarded by source_version, so a late or duplicate event never moves the
-- row backwards. Fleet's own facts (leave, shift, qualifications, work) stay
-- in their own tables; availability reads this row as one more input and
-- falls back to the on-read derivation when no row exists.
CREATE TABLE IF NOT EXISTS fleet_partner_provider_availability_projections (
    membership_id      text PRIMARY KEY REFERENCES fleet_partner_organization_provider_memberships (id) ON DELETE CASCADE,
    organization_id    text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE CASCADE,
    provider_service   text NOT NULL,
    provider_id        text NOT NULL,
    availability_state text NOT NULL CHECK (availability_state IN ('ONLINE', 'OFFLINE', 'UNAVAILABLE')),
    reason_code        text NOT NULL DEFAULT '',
    location           jsonb,
    last_event_id      text NOT NULL,
    source_version     bigint NOT NULL CHECK (source_version > 0),
    reported_at        timestamptz NOT NULL,
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_fleet_partner_provider_availability_org
    ON fleet_partner_provider_availability_projections (organization_id, availability_state);
