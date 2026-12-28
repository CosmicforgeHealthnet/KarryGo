-- Staff are invited, not added: a new staff member is 'invited' until they
-- accept at sign-in. 'declined' is an invite they turned down or the
-- business withdrew; 'left' is someone who removed themselves. Only
-- 'active' staff can sign in to the business.
ALTER TABLE vendor_staff DROP CONSTRAINT IF EXISTS vendor_staff_status_check;
ALTER TABLE vendor_staff ADD CONSTRAINT vendor_staff_status_check
    CHECK (status IN ('active', 'suspended', 'invited', 'declined', 'left'));

CREATE INDEX IF NOT EXISTS vendor_staff_user_invited_idx
    ON vendor_staff (user_id) WHERE status = 'invited';
