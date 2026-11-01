-- Customer self-service account deletion.
--
-- A deleted customer keeps its row (admin evidence tables reference it with
-- ON DELETE RESTRICT) but loses every identifier and personal field, so the
-- same phone or email can sign up as a brand new customer. This service
-- re-applies every migration on each MIGRATION=true boot, so every statement
-- is idempotent.
ALTER TABLE customers ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

ALTER TABLE customers DROP CONSTRAINT IF EXISTS customers_check;
ALTER TABLE customers DROP CONSTRAINT IF EXISTS customers_identifier_required;
ALTER TABLE customers ADD CONSTRAINT customers_identifier_required
    CHECK (phone IS NOT NULL OR email IS NOT NULL OR deleted_at IS NOT NULL);

ALTER TABLE customers DROP CONSTRAINT IF EXISTS customers_deleted_status;
ALTER TABLE customers ADD CONSTRAINT customers_deleted_status
    CHECK ((status = 'deleted') = (deleted_at IS NOT NULL));
