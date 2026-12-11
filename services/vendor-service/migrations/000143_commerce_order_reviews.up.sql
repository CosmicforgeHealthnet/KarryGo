-- A customer's rating of a shop or restaurant for one delivered vendor order.
-- One review per vendor order; the branch's average is read from here.
CREATE TABLE commerce_order_reviews (
    id              text PRIMARY KEY,
    vendor_order_id text NOT NULL UNIQUE,
    parent_order_id text NOT NULL,
    customer_id     text NOT NULL,
    business_id     text NOT NULL,
    branch_id       text NOT NULL,
    rating          smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
    tags            text[] NOT NULL DEFAULT '{}',
    comment         text NOT NULL DEFAULT '' CHECK (length(comment) <= 1000),
    created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX commerce_order_reviews_branch_idx
    ON commerce_order_reviews (branch_id, created_at DESC);
CREATE INDEX commerce_order_reviews_business_idx
    ON commerce_order_reviews (business_id, created_at DESC);
