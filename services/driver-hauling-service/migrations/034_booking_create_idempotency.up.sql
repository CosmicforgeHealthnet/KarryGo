-- Customer-scoped Idempotency-Key for booking creation. A retried create with
-- the same key and body returns the booking already made; the same key with a
-- different body is refused. Existing bookings keep NULL keys.

ALTER TABLE haulage_bookings
  ADD COLUMN IF NOT EXISTS create_idempotency_key TEXT NULL,
  ADD COLUMN IF NOT EXISTS create_request_fingerprint TEXT NOT NULL DEFAULT '';

CREATE UNIQUE INDEX IF NOT EXISTS haulage_booking_create_idempotency
  ON haulage_bookings (customer_id, create_idempotency_key)
  WHERE create_idempotency_key IS NOT NULL;
