UPDATE fleet_partner_eligibility_policies SET status = 'ARCHIVED', archived_at = now()
    WHERE id = 'elp_default_invoice_void' AND status = 'ACTIVE';
DROP TABLE IF EXISTS fleet_partner_invoice_status_history;
UPDATE fleet_partner_invoices SET status = 'DRAFT' WHERE status = 'REJECTED';
UPDATE fleet_partner_invoices SET status = 'CANCELLED' WHERE status = 'VOIDED';
ALTER TABLE fleet_partner_invoices
    DROP COLUMN IF EXISTS void_credit_note_id,
    DROP COLUMN IF EXISTS voided_at,
    DROP COLUMN IF EXISTS rejection_reason,
    DROP COLUMN IF EXISTS approved_by,
    DROP COLUMN IF EXISTS submitted_by;
ALTER TABLE fleet_partner_invoices DROP CONSTRAINT IF EXISTS fleet_partner_invoices_status_check;
ALTER TABLE fleet_partner_invoices ADD CONSTRAINT fleet_partner_invoices_status_check
    CHECK (status IN ('DRAFT','PENDING_APPROVAL','APPROVED','ISSUED','PARTIALLY_PAID','PAID','OVERDUE',
                      'CANCELLED','CREDITED','WRITTEN_OFF'));
