-- Pricing writes through the Bridge carry Centralized Admin (HQ) approvals
-- (KG5). The Bridge records each one in admin_hq_approvals as an APPROVED row
-- (source HQ, kind PRICING) bound to the exact pricing command it authorizes
-- and consumes it once, before the Pricing owner is called. Pricing then runs
-- its own four-eye rule with the HQ approver.
-- Backward-aware: only the kind check widens; existing rows are unaffected.
ALTER TABLE admin_hq_approvals DROP CONSTRAINT IF EXISTS admin_hq_approvals_kind_check;
ALTER TABLE admin_hq_approvals ADD CONSTRAINT admin_hq_approvals_kind_check CHECK (kind IN ('CAMPAIGN','EXPORT','PRICING'));
