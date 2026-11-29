-- Customers withdraw their top-up wallet (customer_available) through the same
-- bank-account, PIN and withdrawal tables providers use; customer rows carry
-- provider_type = 'customer'. Referral and promotional balances stay
-- spend-only, so only this new funding source is added.
ALTER TABLE withdrawals DROP CONSTRAINT IF EXISTS withdrawals_funding_source_check;
ALTER TABLE withdrawals ADD CONSTRAINT withdrawals_funding_source_check
    CHECK (funding_source IN ('job_earnings', 'referral_earnings', 'customer_wallet'));
