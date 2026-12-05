-- SECTION30-CLEANUP-RELEASE: CHECK widening and additive tables/columns only; the only UPDATE re-activates the platform-default approval policy row this migration inserts (if a rollback archived it). No rows are deleted and no released column is dropped.
-- Section 58.9 (W2): invoice REJECTED and VOIDED states, submitter/approver
-- for the self-approval rule, an append-only status history, and the
-- platform-default approval policy for voiding an issued invoice.
ALTER TABLE fleet_partner_invoices DROP CONSTRAINT IF EXISTS fleet_partner_invoices_status_check;
ALTER TABLE fleet_partner_invoices ADD CONSTRAINT fleet_partner_invoices_status_check
    CHECK (status IN ('DRAFT','PENDING_APPROVAL','APPROVED','REJECTED','ISSUED','PARTIALLY_PAID','PAID','OVERDUE',
                      'CANCELLED','VOIDED','CREDITED','WRITTEN_OFF'));

ALTER TABLE fleet_partner_invoices
    ADD COLUMN IF NOT EXISTS submitted_by text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS approved_by text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS rejection_reason text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS voided_at timestamptz,
    ADD COLUMN IF NOT EXISTS void_credit_note_id text;

CREATE TABLE IF NOT EXISTS fleet_partner_invoice_status_history (
    id                 text PRIMARY KEY,
    organization_id    text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    invoice_id         text NOT NULL REFERENCES fleet_partner_invoices (id) ON DELETE RESTRICT,
    previous_status    text NOT NULL,
    new_status         text NOT NULL,
    command            text NOT NULL,
    actor_type         text NOT NULL,
    actor_id           text NOT NULL,
    reason             text NOT NULL DEFAULT '',
    approval_reference text NOT NULL DEFAULT '',
    invoice_version    bigint NOT NULL,
    occurred_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_fleet_partner_invoice_status_history
    ON fleet_partner_invoice_status_history (organization_id, invoice_id, occurred_at);
DROP TRIGGER IF EXISTS trg_fleet_partner_invoice_status_history_append_only ON fleet_partner_invoice_status_history;
CREATE TRIGGER trg_fleet_partner_invoice_status_history_append_only
    BEFORE UPDATE OR DELETE ON fleet_partner_invoice_status_history
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();

INSERT INTO fleet_partner_eligibility_policies
    (id, organization_id, policy_key, operation_type, version, approval_required, minimum_approvals,
     eligible_role_ids, self_approval_allowed, separation_of_duties, approval_ttl_seconds)
VALUES ('elp_default_invoice_void', NULL, 'INVOICE_VOID', 'INVOICE_VOID', 1, true, 1,
        '["rol_system_owner","rol_system_admin","rol_system_finance"]'::jsonb, false, true, 604800)
ON CONFLICT (id) DO NOTHING;
UPDATE fleet_partner_eligibility_policies SET status = 'ACTIVE', archived_at = NULL
    WHERE id = 'elp_default_invoice_void' AND status = 'ARCHIVED';
