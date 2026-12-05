-- Who suspended a vendor staff member. A vendor business suspends and
-- reactivates its own staff (VENDOR). Centralized Admin (HQ) may apply a
-- platform safety suspension through the admin bridge (PLATFORM); the vendor
-- cannot lift a platform suspension, and HQ reinstates only what the platform
-- suspended. Existing suspended rows were vendor decisions.
ALTER TABLE vendor_staff
    ADD COLUMN IF NOT EXISTS suspension_source text
        CHECK (suspension_source IS NULL OR suspension_source IN ('VENDOR', 'PLATFORM'));

UPDATE vendor_staff SET suspension_source = 'VENDOR'
 WHERE status = 'suspended' AND suspension_source IS NULL;

-- An active staff member carries no suspension source.
ALTER TABLE vendor_staff
    ADD CONSTRAINT vendor_staff_suspension_source_chk
        CHECK (status = 'suspended' OR suspension_source IS NULL);
