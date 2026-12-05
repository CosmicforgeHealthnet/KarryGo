-- W7 Section 62.7: fuel-anomaly worker. Each detected anomaly is a review
-- flag (never a deduction or sanction) and emits
-- fuel_transaction.anomaly_detected exactly once per (record, rule).
CREATE TABLE IF NOT EXISTS fleet_partner_fuel_anomaly_flags (
 id text PRIMARY KEY,
 organization_id text NOT NULL REFERENCES fleet_partner_organizations(id) ON DELETE RESTRICT,
 fuel_record_id text NOT NULL REFERENCES fleet_partner_fuel_records(id) ON DELETE RESTRICT,
 asset_id text NOT NULL,
 rule text NOT NULL CHECK (rule IN ('DUPLICATE','QUANTITY_EXCEEDS_CAPACITY','ODOMETER_REGRESSION')),
 related_fuel_record_id text NOT NULL DEFAULT '',
 details jsonb NOT NULL DEFAULT '{}'::jsonb,
 review_status text NOT NULL DEFAULT 'OPEN' CHECK (review_status IN ('OPEN','REVIEWED','DISMISSED')),
 detected_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (fuel_record_id, rule)
);
CREATE INDEX IF NOT EXISTS idx_fleet_fuel_anomaly_flags_org ON fleet_partner_fuel_anomaly_flags (organization_id, review_status, detected_at DESC);
CREATE INDEX IF NOT EXISTS idx_fleet_fuel_records_asset_time ON fleet_partner_fuel_records (organization_id, asset_id, recorded_at, id);
