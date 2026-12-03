-- W3 / spec 57.2: provider_branch_assignments.
--
-- A provider may work from one primary branch and any number of secondary
-- branches over time. Each row is one placement with a start and (once
-- ended) an end. At most one active primary row exists per membership, and
-- the membership's home_branch_id is kept equal to it by the use case that
-- writes this table (POST /providers/{id}/branches, PATCH /providers/{id},
-- provider creation), so every older reader of home_branch_id stays correct.
CREATE TABLE IF NOT EXISTS fleet_partner_provider_branch_assignments (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    membership_id   text NOT NULL REFERENCES fleet_partner_organization_provider_memberships (id) ON DELETE RESTRICT,
    branch_id       text NOT NULL REFERENCES fleet_partner_branches (id) ON DELETE RESTRICT,
    starts_at       timestamptz NOT NULL DEFAULT now(),
    ends_at         timestamptz,
    is_primary      boolean NOT NULL DEFAULT false,
    created_by      text NOT NULL DEFAULT '',
    created_at      timestamptz NOT NULL DEFAULT now(),
    CHECK (ends_at IS NULL OR ends_at >= starts_at)
);

-- One active primary per membership; one active placement per branch.
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_provider_branch_active_primary
    ON fleet_partner_provider_branch_assignments (organization_id, membership_id)
    WHERE is_primary AND ends_at IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_provider_branch_active_branch
    ON fleet_partner_provider_branch_assignments (organization_id, membership_id, branch_id)
    WHERE ends_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_fleet_provider_branch_assignments_branch
    ON fleet_partner_provider_branch_assignments (organization_id, branch_id)
    WHERE ends_at IS NULL;

-- Existing memberships: their home branch becomes the active primary
-- placement, so the history starts from the state already in force.
INSERT INTO fleet_partner_provider_branch_assignments
    (id, organization_id, membership_id, branch_id, starts_at, is_primary, created_by, created_at)
SELECT 'pba_' || md5(m.id), m.organization_id, m.id, m.home_branch_id,
       COALESCE(m.joined_at, m.created_at), true, 'migration', now()
FROM fleet_partner_organization_provider_memberships m
JOIN fleet_partner_branches b ON b.organization_id = m.organization_id AND b.id = m.home_branch_id
WHERE m.home_branch_id IS NOT NULL
ON CONFLICT DO NOTHING;
