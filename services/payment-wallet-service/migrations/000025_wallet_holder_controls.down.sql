-- Evidence-preserving rollback: refused once any holder was changed, any
-- adjustment posted or any PIN reset by an administrator.
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM wallet_holder_history) OR EXISTS (SELECT 1 FROM wallet_adjustments)
    OR EXISTS (SELECT 1 FROM provider_transaction_pins WHERE reset_at IS NOT NULL) THEN
  RAISE EXCEPTION 'Wallet holder control evidence cannot be rolled back';
 END IF;
END $$;
DELETE FROM finance_approval_policies WHERE operation = 'WALLET_ADJUSTMENT_APPROVAL';
ALTER TABLE finance_approval_policies DROP COLUMN allow_negative_balance;
ALTER TABLE provider_transaction_pins DROP COLUMN reset_by;
ALTER TABLE provider_transaction_pins DROP COLUMN reset_at;
ALTER TABLE provider_transaction_pins DROP COLUMN admin_version;
DROP TRIGGER wallet_adjustments_immutable ON wallet_adjustments;
DROP TABLE wallet_adjustments;
DROP TRIGGER wallet_holder_history_immutable ON wallet_holder_history;
DROP TABLE wallet_holder_history;
DROP TRIGGER wallet_holder_on_account ON wallet_accounts;
DROP FUNCTION wallet_holder_on_account();
DROP TABLE wallet_holders;
