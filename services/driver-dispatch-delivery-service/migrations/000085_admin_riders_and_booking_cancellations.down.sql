-- Rider suspensions and cancellation requests are evidence; roll back only while empty.
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM dispatch_rider_account_suspensions) OR EXISTS(SELECT 1 FROM admin_booking_cancellations)
    OR EXISTS(SELECT 1 FROM dispatch_admin_intervention_heads WHERE subject_kind IN ('riders','bookings')) THEN
  RAISE EXCEPTION 'Dispatch HQ rider/booking evidence requires an approved forward retention migration';
 END IF;
END $$;
DROP TABLE admin_booking_cancellations;
DROP FUNCTION admin_booking_cancellations_guard();
DROP FUNCTION admin_booking_cancellations_no_truncate();
DROP TABLE dispatch_rider_account_suspensions;
DROP FUNCTION dispatch_rider_account_suspensions_guard();
ALTER TABLE dispatch_admin_intervention_records DROP CONSTRAINT IF EXISTS dispatch_admin_intervention_records_action_check;
ALTER TABLE dispatch_admin_intervention_records ADD CONSTRAINT dispatch_admin_intervention_records_action_check
 CHECK (action IN ('RETRY_INCIDENT_RECOVERY','ESCALATE_INCIDENT_RECOVERY','REQUEST_REASSIGNMENT','RETRY_RETURN_ASSIGNMENT','REQUEST_DELIVERY_REPLAN')) NOT VALID;
ALTER TABLE dispatch_admin_intervention_heads DROP CONSTRAINT IF EXISTS dispatch_admin_intervention_heads_subject_kind_check;
ALTER TABLE dispatch_admin_intervention_heads ADD CONSTRAINT dispatch_admin_intervention_heads_subject_kind_check
 CHECK (subject_kind IN ('incidents','missions','returns','delivery-recoveries')) NOT VALID;
