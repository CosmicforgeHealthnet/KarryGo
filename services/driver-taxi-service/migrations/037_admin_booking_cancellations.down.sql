-- Cancellation requests are evidence; roll back only while empty.
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM admin_booking_cancellations) THEN
  RAISE EXCEPTION 'admin booking cancellation evidence requires an approved forward retention migration';
 END IF;
END $$;
DROP TABLE admin_booking_cancellations;
DROP FUNCTION admin_booking_cancellations_guard();
DROP FUNCTION admin_booking_cancellations_no_truncate();
