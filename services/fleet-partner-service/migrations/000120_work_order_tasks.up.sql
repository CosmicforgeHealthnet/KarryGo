-- W3 / spec 57.5: work_order_tasks.
--
-- The checklist of a work order. A work order with tasks can be completed
-- only once every task is DONE (or SKIPPED with a result note); a work order
-- with no tasks completes as before.
CREATE TABLE IF NOT EXISTS fleet_partner_work_order_tasks (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    work_order_id   text NOT NULL REFERENCES fleet_partner_work_orders (id) ON DELETE RESTRICT,
    sequence_no     integer NOT NULL CHECK (sequence_no > 0),
    description     text NOT NULL CHECK (length(description) BETWEEN 1 AND 1000),
    status          text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'DONE', 'SKIPPED')),
    labour_minutes  integer NOT NULL DEFAULT 0 CHECK (labour_minutes >= 0),
    result_note     text NOT NULL DEFAULT '',
    completed_by    text NOT NULL DEFAULT '',
    completed_at    timestamptz,
    created_by      text NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (work_order_id, sequence_no),
    CHECK ((status = 'PENDING') = (completed_at IS NULL)),
    CHECK (status <> 'SKIPPED' OR result_note <> '')
);
CREATE INDEX IF NOT EXISTS idx_fleet_work_order_tasks_open
    ON fleet_partner_work_order_tasks (organization_id, work_order_id) WHERE status = 'PENDING';
