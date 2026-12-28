-- Reverse of 034.
DROP INDEX IF EXISTS haulage_booking_create_idempotency;
ALTER TABLE haulage_bookings
  DROP COLUMN IF EXISTS create_request_fingerprint,
  DROP COLUMN IF EXISTS create_idempotency_key;
