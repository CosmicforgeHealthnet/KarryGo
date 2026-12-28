-- Cancellation requests are evidence; roll back only while empty.
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM admin_booking_cancellations) OR EXISTS(SELECT 1 FROM hauling_admin_intervention_heads WHERE subject_kind='missions') THEN
  RAISE EXCEPTION 'admin booking cancellation evidence requires an approved forward retention migration';
 END IF;
END $$;
DROP TABLE admin_booking_cancellations;
DROP FUNCTION admin_booking_cancellations_guard();
DROP FUNCTION admin_booking_cancellations_no_truncate();
ALTER TABLE hauling_admin_intervention_heads DROP CONSTRAINT IF EXISTS hauling_admin_intervention_heads_subject_kind_check;
ALTER TABLE hauling_admin_intervention_heads ADD CONSTRAINT hauling_admin_intervention_heads_subject_kind_check
 CHECK (subject_kind IN ('trucks','providers','booking-cargo-inputs','recoveries','product-eligibility')) NOT VALID;
