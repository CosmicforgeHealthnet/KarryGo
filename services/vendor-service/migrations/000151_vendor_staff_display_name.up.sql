-- A staff member's name, so the business sees people rather than sign-in
-- emails (staff list, choosing a rider) and a customer sees their rider's
-- first name. The owner types it when inviting; the person can correct it.
ALTER TABLE vendor_staff
    ADD COLUMN IF NOT EXISTS display_name text NOT NULL DEFAULT ''
        CHECK (char_length(display_name) <= 80);
