ALTER TABLE vendor_staff DROP CONSTRAINT IF EXISTS vendor_staff_suspension_source_chk;
ALTER TABLE vendor_staff DROP COLUMN IF EXISTS suspension_source;
