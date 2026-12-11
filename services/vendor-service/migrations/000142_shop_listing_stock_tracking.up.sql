-- A listing either counts its stock (checkout reserves it, and it cannot be
-- oversold) or does not (a market trader's tomatoes: always available until
-- the vendor marks it sold out). Existing listings keep counting.
ALTER TABLE shop_branch_listings
    ADD COLUMN stock_tracking text NOT NULL DEFAULT 'TRACKED'
        CHECK (stock_tracking IN ('TRACKED', 'UNTRACKED')),
    ADD COLUMN sold_out boolean NOT NULL DEFAULT false;
