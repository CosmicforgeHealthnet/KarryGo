-- A staff member asks, from the app, for their account to be deleted (a
-- Google Play requirement). The request is recorded here and completed by
-- Karryam's team; nothing is erased at request time.
CREATE TABLE IF NOT EXISTS vendor_account_deletion_requests (
    id text PRIMARY KEY,
    vendor_id text NOT NULL,
    staff_id text NOT NULL REFERENCES vendor_staff (id),
    reason text NOT NULL DEFAULT '' CHECK (length(reason) <= 500),
    status text NOT NULL DEFAULT 'REQUESTED'
        CHECK (status IN ('REQUESTED', 'COMPLETED', 'CANCELLED')),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

-- One open request per person: asking twice changes nothing.
CREATE UNIQUE INDEX IF NOT EXISTS vendor_account_deletion_requests_open_unique
    ON vendor_account_deletion_requests (staff_id)
    WHERE status = 'REQUESTED';
