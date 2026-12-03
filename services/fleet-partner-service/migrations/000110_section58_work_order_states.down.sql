UPDATE fleet_partner_eligibility_policies SET status = 'ARCHIVED', archived_at = now()
    WHERE id = 'elp_default_work_order_approval' AND status = 'ACTIVE';
UPDATE fleet_partner_work_orders SET status = 'APPROVED' WHERE status = 'SCHEDULED';
UPDATE fleet_partner_work_orders SET status = 'IN_PROGRESS' WHERE status IN ('WAITING_PARTS','QUALITY_CHECK');
UPDATE fleet_partner_work_orders SET status = 'COMPLETED' WHERE status = 'RETURNED_TO_SERVICE';
ALTER TABLE fleet_partner_work_orders
    DROP CONSTRAINT IF EXISTS chk_fleet_partner_work_orders_cost_pair,
    DROP COLUMN IF EXISTS approval_request_id,
    DROP COLUMN IF EXISTS submitted_by,
    DROP COLUMN IF EXISTS requested_by,
    DROP COLUMN IF EXISTS cost_currency,
    DROP COLUMN IF EXISTS estimated_cost_minor;
ALTER TABLE fleet_partner_work_orders DROP CONSTRAINT IF EXISTS fleet_partner_work_orders_status_check;
ALTER TABLE fleet_partner_work_orders ADD CONSTRAINT fleet_partner_work_orders_status_check
    CHECK (status IN ('DRAFT','PENDING_APPROVAL','APPROVED','IN_PROGRESS','COMPLETED','CANCELLED'));
