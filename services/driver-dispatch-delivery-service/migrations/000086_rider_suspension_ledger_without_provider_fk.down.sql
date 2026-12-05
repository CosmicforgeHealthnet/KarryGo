-- Restore the 000085 foreign key. NOT VALID so a suspension whose provider row
-- no longer exists does not block the rollback; new rows are checked.
ALTER TABLE dispatch_rider_account_suspensions DROP CONSTRAINT IF EXISTS dispatch_rider_account_suspensions_provider_id_fkey;
ALTER TABLE dispatch_rider_account_suspensions ADD CONSTRAINT dispatch_rider_account_suspensions_provider_id_fkey
 FOREIGN KEY (provider_id) REFERENCES providers(id) ON DELETE RESTRICT NOT VALID;
