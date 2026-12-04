-- SECTION30-CLEANUP-RELEASE: CHECK widening and additive tables/columns only; the only UPDATE re-activates the platform-default approval policy row this migration inserts (if a rollback archived it). No rows are deleted and no released column is dropped.
-- Section 58.8 (W2): work-order SCHEDULED, WAITING_PARTS, QUALITY_CHECK and
-- RETURNED_TO_SERVICE; estimated cost for threshold approval; requester and
-- submitter for the requester-is-not-approver rule; the approval request a
-- high-cost approval relied on; and the platform-default approval policy.
ALTER TABLE fleet_partner_work_orders DROP CONSTRAINT IF EXISTS fleet_partner_work_orders_status_check;
ALTER TABLE fleet_partner_work_orders ADD CONSTRAINT fleet_partner_work_orders_status_check
    CHECK (status IN ('DRAFT','PENDING_APPROVAL','APPROVED','SCHEDULED','IN_PROGRESS','WAITING_PARTS',
                      'QUALITY_CHECK','COMPLETED','RETURNED_TO_SERVICE','CANCELLED'));

ALTER TABLE fleet_partner_work_orders
    ADD COLUMN IF NOT EXISTS estimated_cost_minor bigint CHECK (estimated_cost_minor IS NULL OR estimated_cost_minor >= 0),
    ADD COLUMN IF NOT EXISTS cost_currency text CHECK (cost_currency IS NULL OR cost_currency ~ '^[A-Z]{3}$'),
    ADD COLUMN IF NOT EXISTS requested_by text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS submitted_by text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS approval_request_id text NOT NULL DEFAULT '',
    ADD CONSTRAINT chk_fleet_partner_work_orders_cost_pair
        CHECK ((estimated_cost_minor IS NULL) = (cost_currency IS NULL));

INSERT INTO fleet_partner_eligibility_policies
    (id, organization_id, policy_key, operation_type, version, approval_required, minimum_approvals,
     eligible_role_ids, self_approval_allowed, separation_of_duties, approval_ttl_seconds)
VALUES ('elp_default_work_order_approval', NULL, 'WORK_ORDER_APPROVAL', 'WORK_ORDER_APPROVAL', 1, true, 1,
        '["rol_system_owner","rol_system_admin","rol_system_fleet"]'::jsonb, false, true, 604800)
ON CONFLICT (id) DO NOTHING;
UPDATE fleet_partner_eligibility_policies SET status = 'ACTIVE', archived_at = NULL
    WHERE id = 'elp_default_work_order_approval' AND status = 'ARCHIVED';
