-- Fails while customer withdrawals exist; that history must not be rewritten.
ALTER TABLE withdrawals DROP CONSTRAINT IF EXISTS withdrawals_funding_source_check;
ALTER TABLE withdrawals ADD CONSTRAINT withdrawals_funding_source_check
    CHECK (funding_source IN ('job_earnings', 'referral_earnings'));
