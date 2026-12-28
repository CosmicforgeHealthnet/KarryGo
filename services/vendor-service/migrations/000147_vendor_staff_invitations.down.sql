DROP INDEX IF EXISTS vendor_staff_user_invited_idx;
UPDATE vendor_staff SET status = 'suspended' WHERE status IN ('invited', 'declined', 'left');
ALTER TABLE vendor_staff DROP CONSTRAINT IF EXISTS vendor_staff_status_check;
ALTER TABLE vendor_staff ADD CONSTRAINT vendor_staff_status_check
    CHECK (status IN ('active', 'suspended'));
