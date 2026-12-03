-- W3 / spec 57.6: receivable_ledger_entries.
--
-- The company's append-only receivables subledger. Each entry records one
-- movement of a receivable's outstanding balance: the invoice issue that
-- opens it, each payment received, each credit note and a write-off. The
-- per-invoice receivable row stays the current-state projection;
-- balance_after_minor on the latest entry always equals its outstanding
-- amount. Amounts are positive minor units; entry_type gives the direction.
CREATE TABLE IF NOT EXISTS fleet_partner_receivable_ledger_entries (
    id                  text PRIMARY KEY,
    organization_id     text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    receivable_id       text NOT NULL REFERENCES fleet_partner_receivable_entries (id) ON DELETE RESTRICT,
    entry_type          text NOT NULL CHECK (entry_type IN ('INVOICE_ISSUED', 'PAYMENT_RECEIVED', 'CREDIT_NOTE', 'WRITE_OFF')),
    amount_minor        bigint NOT NULL CHECK (amount_minor > 0),
    currency            text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    balance_after_minor bigint NOT NULL CHECK (balance_after_minor >= 0),
    source_type         text NOT NULL CHECK (source_type IN ('INVOICE', 'PAYMENT_EVENT', 'CREDIT_NOTE', 'WRITE_OFF')),
    source_id           text NOT NULL,
    created_by          text NOT NULL DEFAULT '',
    occurred_at         timestamptz NOT NULL DEFAULT now(),
    UNIQUE (organization_id, source_type, source_id, entry_type)
);
CREATE INDEX IF NOT EXISTS idx_fleet_receivable_ledger_receivable
    ON fleet_partner_receivable_ledger_entries (organization_id, receivable_id, occurred_at, id);

DROP TRIGGER IF EXISTS trg_fleet_receivable_ledger_append_only ON fleet_partner_receivable_ledger_entries;
CREATE TRIGGER trg_fleet_receivable_ledger_append_only
    BEFORE UPDATE OR DELETE ON fleet_partner_receivable_ledger_entries
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_forbid_mutation();

-- Receivables opened before the subledger existed get their history
-- replayed: the issue (gross of later credit notes), each credit note and
-- each recorded payment, in time order with running balances.
WITH receivables AS (
    SELECT r.*, COALESCE((SELECT sum(c.amount_minor) FROM fleet_partner_credit_notes c
                          WHERE c.organization_id = r.organization_id AND c.invoice_id = r.invoice_id), 0) AS credited
    FROM fleet_partner_receivable_entries r
), movements AS (
    SELECT r.organization_id, r.id AS receivable_id, 'INVOICE_ISSUED' AS entry_type, r.original_amount_minor + r.credited AS amount,
           r.currency, 'INVOICE' AS source_type, r.invoice_id AS source_id, r.created_at AS occurred_at, 0 AS ord, 1 AS sign
    FROM receivables r WHERE r.original_amount_minor + r.credited > 0
    UNION ALL
    SELECT r.organization_id, r.id, 'CREDIT_NOTE', c.amount_minor, r.currency, 'CREDIT_NOTE', c.id, c.created_at, 1, -1
    FROM receivables r JOIN fleet_partner_credit_notes c ON c.organization_id = r.organization_id AND c.invoice_id = r.invoice_id
    UNION ALL
    SELECT r.organization_id, r.id, 'PAYMENT_RECEIVED', p.amount_minor, r.currency, 'PAYMENT_EVENT', p.source_event_id, p.received_at, 2, -1
    FROM receivables r JOIN fleet_partner_receivable_payment_history p ON p.organization_id = r.organization_id AND p.receivable_id = r.id
)
INSERT INTO fleet_partner_receivable_ledger_entries
    (id, organization_id, receivable_id, entry_type, amount_minor, currency, balance_after_minor,
     source_type, source_id, created_by, occurred_at)
SELECT 'rle_' || md5(source_type || ':' || source_id || ':' || entry_type), organization_id, receivable_id, entry_type, amount,
       currency,
       GREATEST(0, sum(sign * amount) OVER (PARTITION BY receivable_id ORDER BY occurred_at, ord, source_id)),
       source_type, source_id, 'migration', occurred_at
FROM movements
ON CONFLICT DO NOTHING;
