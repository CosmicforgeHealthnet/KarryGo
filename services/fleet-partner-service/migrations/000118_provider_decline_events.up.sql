-- W3 / spec 57.2: provider_decline_events.
--
-- One append-only row per provider decline, whatever the path: a declined
-- marketplace assignment, a declined organization offer, or a declined
-- private assignment. The table exists so declines are read from one place
-- with one safety classification. It is never a sanction: nothing reads it
-- to penalise a provider, and no row is ever updated or deleted (the
-- trigger below and the runtime role's grants both enforce that).
CREATE TABLE IF NOT EXISTS fleet_partner_provider_decline_events (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    -- No foreign key: private assignments carry their membership as an
    -- opaque reference too, and a decline must never fail to be recorded.
    membership_id   text NOT NULL,
    -- The declined assignment. NULL for an offer decline: no assignment
    -- exists until a provider accepts.
    assignment_id   text,
    reason_code     text NOT NULL DEFAULT '',
    -- Free text stays with safety review; the read API never returns it.
    reason_text     text NOT NULL DEFAULT '',
    safety_related  boolean NOT NULL DEFAULT false,
    source_type     text NOT NULL CHECK (source_type IN ('MARKETPLACE_ASSIGNMENT', 'ORGANIZATION_OFFER', 'PRIVATE_ASSIGNMENT')),
    source_id       text NOT NULL,
    occurred_at     timestamptz NOT NULL DEFAULT now(),
    metadata        jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(metadata) = 'object'),
    UNIQUE (source_type, source_id)
);
CREATE INDEX IF NOT EXISTS idx_fleet_provider_decline_events_membership
    ON fleet_partner_provider_decline_events (organization_id, membership_id, occurred_at DESC);

DROP TRIGGER IF EXISTS trg_fleet_provider_decline_events_append_only ON fleet_partner_provider_decline_events;
CREATE TRIGGER trg_fleet_provider_decline_events_append_only
    BEFORE UPDATE OR DELETE ON fleet_partner_provider_decline_events
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();

-- Declines recorded before this table existed, from each source.
INSERT INTO fleet_partner_provider_decline_events
    (id, organization_id, membership_id, assignment_id, reason_code, reason_text, safety_related,
     source_type, source_id, occurred_at, metadata)
SELECT 'pde_' || md5('MARKETPLACE_ASSIGNMENT:' || r.id), r.organization_id, r.membership_id, r.assignment_id,
       COALESCE(r.reason_code, ''), COALESCE(r.reason_text, ''), r.safety_related,
       'MARKETPLACE_ASSIGNMENT', r.id, r.occurred_at, jsonb_build_object('backfilled', true)
FROM fleet_partner_assignment_responses r
WHERE r.response = 'DECLINED'
ON CONFLICT DO NOTHING;

INSERT INTO fleet_partner_provider_decline_events
    (id, organization_id, membership_id, assignment_id, reason_code, reason_text, safety_related,
     source_type, source_id, occurred_at, metadata)
SELECT 'pde_' || md5('ORGANIZATION_OFFER:' || rc.id), rc.organization_id, rc.membership_id, NULL,
       COALESCE(rc.reason_code, ''), COALESCE(rc.reason_text, ''),
       upper(COALESCE(rc.reason_code, '')) ~ '(UNSAFE|DEFECT|SAFETY)',
       'ORGANIZATION_OFFER', rc.id, COALESCE(rc.responded_at, rc.updated_at),
       jsonb_build_object('backfilled', true, 'offerId', rc.offer_id)
FROM fleet_partner_provider_offer_recipients rc
WHERE rc.status = 'DECLINED'
ON CONFLICT DO NOTHING;

INSERT INTO fleet_partner_provider_decline_events
    (id, organization_id, membership_id, assignment_id, reason_code, reason_text, safety_related,
     source_type, source_id, occurred_at, metadata)
SELECT 'pde_' || md5('PRIVATE_ASSIGNMENT:' || d.id), a.organization_id, a.provider_membership_id, a.id,
       d.reason_code, d.safe_note,
       d.safety_protected OR upper(d.reason_code) ~ '(UNSAFE|DEFECT|SAFETY)',
       'PRIVATE_ASSIGNMENT', d.id, d.decided_at, jsonb_build_object('backfilled', true)
FROM fleet_partner_private_assignment_decisions d
JOIN fleet_partner_private_assignments a ON a.organization_id = d.organization_id AND a.id = d.assignment_id
WHERE d.decision = 'DECLINE'
ON CONFLICT DO NOTHING;
