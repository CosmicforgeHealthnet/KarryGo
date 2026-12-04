-- Section 58.10 (W2): append-only warehouse receipt status history.
CREATE TABLE IF NOT EXISTS fleet_partner_warehouse_receipt_status_history (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    receipt_id      text NOT NULL REFERENCES fleet_partner_warehouse_receipts (id) ON DELETE RESTRICT,
    previous_status text NOT NULL,
    new_status      text NOT NULL,
    command         text NOT NULL,
    actor_id        text NOT NULL,
    reason          text NOT NULL DEFAULT '',
    receipt_version bigint NOT NULL,
    occurred_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_fleet_partner_receipt_status_history
    ON fleet_partner_warehouse_receipt_status_history (organization_id, receipt_id, occurred_at);
DROP TRIGGER IF EXISTS trg_fleet_partner_receipt_status_history_append_only ON fleet_partner_warehouse_receipt_status_history;
CREATE TRIGGER trg_fleet_partner_receipt_status_history_append_only
    BEFORE UPDATE OR DELETE ON fleet_partner_warehouse_receipt_status_history
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();
