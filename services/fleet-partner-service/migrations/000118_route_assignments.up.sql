-- W3 / spec 57.5: route_assignments.
--
-- One row per publication of a route plan to a provider: who drives it, on
-- which organization asset (when the vehicle reference resolves to one),
-- and by when the provider must answer. The per-stop private assignments
-- created at publication stay the unit the provider answers; this row
-- follows them: ACCEPTED once every stop is accepted, DECLINED or EXPIRED
-- as soon as one stop is, CANCELLED when the route is cancelled.
CREATE TABLE IF NOT EXISTS fleet_partner_route_assignments (
    id                text PRIMARY KEY,
    organization_id   text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    route_plan_id     text NOT NULL REFERENCES fleet_partner_route_plans (id) ON DELETE RESTRICT,
    membership_id     text NOT NULL,
    asset_id          text REFERENCES fleet_partner_assets (id) ON DELETE RESTRICT,
    status            text NOT NULL DEFAULT 'PENDING_RESPONSE'
                      CHECK (status IN ('PENDING_RESPONSE', 'ACCEPTED', 'DECLINED', 'EXPIRED', 'CANCELLED')),
    assigned_at       timestamptz NOT NULL DEFAULT now(),
    response_deadline timestamptz NOT NULL,
    accepted_at       timestamptz,
    declined_at       timestamptz,
    version           bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    updated_at        timestamptz NOT NULL DEFAULT now(),
    CHECK ((status = 'ACCEPTED') = (accepted_at IS NOT NULL)),
    CHECK (status <> 'DECLINED' OR declined_at IS NOT NULL)
);
-- A route plan is published once (PUBLISHED is not re-enterable).
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_route_assignments_plan
    ON fleet_partner_route_assignments (organization_id, route_plan_id);
CREATE INDEX IF NOT EXISTS idx_fleet_route_assignments_membership
    ON fleet_partner_route_assignments (organization_id, membership_id, status);
