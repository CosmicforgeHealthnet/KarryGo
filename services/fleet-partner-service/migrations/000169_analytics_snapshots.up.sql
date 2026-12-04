-- W7 Section 62.12: analytics-snapshot durable job. One immutable snapshot
-- per (organization, granularity, period, model version); a new model
-- version produces a new row instead of rewriting history.
CREATE TABLE IF NOT EXISTS fleet_partner_analytics_snapshots (
 id text PRIMARY KEY,
 organization_id text NOT NULL REFERENCES fleet_partner_organizations(id) ON DELETE RESTRICT,
 granularity text NOT NULL CHECK (granularity IN ('HOURLY','DAILY','MONTHLY')),
 period_start timestamptz NOT NULL,
 period_end timestamptz NOT NULL,
 model_version text NOT NULL CHECK (model_version <> ''),
 metrics jsonb NOT NULL,
 generated_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (organization_id, granularity, period_start, model_version),
 CHECK (period_end > period_start)
);
CREATE INDEX IF NOT EXISTS idx_fleet_analytics_snapshots_org ON fleet_partner_analytics_snapshots (organization_id, granularity, period_start DESC);
DROP TRIGGER IF EXISTS trg_fleet_analytics_snapshots_append_only ON fleet_partner_analytics_snapshots;
CREATE TRIGGER trg_fleet_analytics_snapshots_append_only BEFORE UPDATE OR DELETE ON fleet_partner_analytics_snapshots
 FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();
