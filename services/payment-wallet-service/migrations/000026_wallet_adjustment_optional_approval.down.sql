-- Evidence-preserving rollback: refused once an adjustment was recorded
-- without an approval, since those rows cannot be changed or removed.
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM wallet_adjustments WHERE approval_id IS NULL) THEN
  RAISE EXCEPTION 'Wallet adjustments recorded without an approval cannot be rolled back';
 END IF;
END $$;
ALTER TABLE wallet_adjustments DROP CONSTRAINT IF EXISTS wallet_adjustments_approval_pair;
ALTER TABLE wallet_adjustments ALTER COLUMN approver_ref SET NOT NULL;
ALTER TABLE wallet_adjustments ALTER COLUMN approval_id SET NOT NULL;
