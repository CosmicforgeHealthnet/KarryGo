-- Evidence-preserving rollback: refused once a driver wallet link exists,
-- because the balances it moved now sit in the driver's wallet and only a
-- reverse transfer (not a schema rollback) could put them back.
DO $$ BEGIN
 IF to_regclass('provider_identity_aliases') IS NOT NULL
    AND EXISTS (SELECT 1 FROM provider_identity_aliases) THEN
  RAISE EXCEPTION 'Driver wallet links exist; they cannot be rolled back';
 END IF;
END $$;
ALTER TABLE provider_transaction_pins DROP COLUMN IF EXISTS pin_set_at;
DROP TABLE IF EXISTS provider_identity_aliases;
DROP FUNCTION IF EXISTS reject_provider_identity_alias_change();
