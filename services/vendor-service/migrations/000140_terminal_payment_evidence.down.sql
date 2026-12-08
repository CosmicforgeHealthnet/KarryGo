-- Reverting is refused if terminal evidence exists; audit rows are never deleted.
-- Keep the payment audit allowlist aligned with terminal leg recording.
ALTER TABLE commerce_payment_events DROP CONSTRAINT commerce_payment_events_action_check;
ALTER TABLE commerce_payment_events ADD CONSTRAINT commerce_payment_events_action_check
 CHECK (action IN (
  'commerce.payment.operation_started',
  'commerce.payment.leg_requested',
  'commerce.payment.leg_held',
  'commerce.payment.leg_failed',
  'commerce.payment.operation_held',
  'commerce.payment.operation_failed',
  'commerce.payment.compensation_started',
  'commerce.payment.compensation_completed',
  'commerce.payment.state_changed'
 ));
