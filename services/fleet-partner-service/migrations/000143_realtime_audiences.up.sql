-- X4 (Section 60 "register realtime audience", gap 60-8): what Fleet last
-- registered with notification-service as each organization's realtime
-- audience (its active staff). The members hash lets the realtime delivery
-- re-register only when the staff list changed; removed_at records that the
-- audience was removed because the organization has no active staff.
CREATE TABLE IF NOT EXISTS fleet_partner_realtime_audiences (
    organization_id text PRIMARY KEY REFERENCES fleet_partner_organizations (id) ON DELETE CASCADE,
    audience_key    text NOT NULL UNIQUE,
    members_hash    text NOT NULL DEFAULT '',
    member_count    int  NOT NULL DEFAULT 0 CHECK (member_count >= 0),
    synced_at       timestamptz NOT NULL DEFAULT now(),
    removed_at      timestamptz,
    updated_at      timestamptz NOT NULL DEFAULT now()
);
