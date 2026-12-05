-- W4 (Section 59): POST /inspections/{id}/items.
-- Inspectors record checklist item results and evidence incrementally while
-- an inspection is open. One row per (inspection, item code), upserted until
-- completion; once the inspection is COMPLETED or CANCELLED the rows are
-- frozen by trigger. The immutable outcome of a completed inspection stays in
-- fleet_partner_inspection_results.
CREATE TABLE IF NOT EXISTS fleet_partner_inspection_item_records (
    id                 text PRIMARY KEY,
    organization_id    text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    inspection_id      text NOT NULL REFERENCES fleet_partner_inspections (id) ON DELETE RESTRICT,
    item_code          text NOT NULL CHECK (item_code <> ''),
    passed             boolean NOT NULL,
    advisory           boolean NOT NULL DEFAULT false,
    evidence_media_ids jsonb NOT NULL DEFAULT '[]'::jsonb,
    note               text NOT NULL DEFAULT '',
    recorded_by        text NOT NULL,
    version            bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now(),
    UNIQUE (inspection_id, item_code)
);

CREATE INDEX IF NOT EXISTS idx_fleet_inspection_item_records_inspection
    ON fleet_partner_inspection_item_records (organization_id, inspection_id);

CREATE OR REPLACE FUNCTION fleet_partner_inspection_item_records_open() RETURNS trigger AS $$
DECLARE
    target text;
    current_status text;
BEGIN
    IF TG_OP = 'DELETE' THEN
        target := OLD.inspection_id;
    ELSE
        target := NEW.inspection_id;
    END IF;
    SELECT status INTO current_status FROM fleet_partner_inspections WHERE id = target;
    IF current_status IS NULL OR current_status NOT IN ('DRAFT', 'IN_PROGRESS') THEN
        RAISE EXCEPTION 'inspection % is not open; recorded items are frozen', target
            USING ERRCODE = 'check_violation';
    END IF;
    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_fleet_inspection_item_records_open
    BEFORE INSERT OR UPDATE OR DELETE ON fleet_partner_inspection_item_records
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_inspection_item_records_open();
