-- HQ control of riders and bookings (KG4).
-- shared-template-sha256: b09dd066c970b0a7d28b6b58a2b6c84183072bb42d238109e85913e96e4c270d
-- 1. The intervention heads/records accept two more subject kinds (riders,
--    bookings) and three more actions. CHECK widening only.
-- 2. dispatch_rider_account_suspensions: the account standing an HQ-approved
--    SUSPEND_RIDER applied, so REINSTATE_RIDER restores only what HQ
--    suspended (never an account the rider deactivated, never a verification
--    suspension decided through the HQ verification inbox).
-- 3. The shared admin booking cancellation request table (shared/go/admincancel),
--    embedded verbatim below.
ALTER TABLE dispatch_admin_intervention_heads DROP CONSTRAINT IF EXISTS dispatch_admin_intervention_heads_subject_kind_check;
ALTER TABLE dispatch_admin_intervention_heads ADD CONSTRAINT dispatch_admin_intervention_heads_subject_kind_check
 CHECK (subject_kind IN ('incidents','missions','returns','delivery-recoveries','riders','bookings'));
ALTER TABLE dispatch_admin_intervention_records DROP CONSTRAINT IF EXISTS dispatch_admin_intervention_records_action_check;
ALTER TABLE dispatch_admin_intervention_records ADD CONSTRAINT dispatch_admin_intervention_records_action_check
 CHECK (action IN ('RETRY_INCIDENT_RECOVERY','ESCALATE_INCIDENT_RECOVERY','REQUEST_REASSIGNMENT','RETRY_RETURN_ASSIGNMENT','REQUEST_DELIVERY_REPLAN','SUSPEND_RIDER','REINSTATE_RIDER','CANCEL_BOOKING'));

CREATE TABLE IF NOT EXISTS dispatch_rider_account_suspensions (
 provider_id uuid PRIMARY KEY REFERENCES providers(id) ON DELETE RESTRICT,
 state text NOT NULL CHECK (state IN ('SUSPENDED','REINSTATED')),
 reason_code text NOT NULL CHECK (reason_code ~ '^[A-Z][A-Z0-9_]{0,63}$'),
 suspended_decision_id uuid NOT NULL,
 suspended_by text NOT NULL,
 suspended_at timestamptz NOT NULL,
 reinstated_decision_id uuid,
 reinstated_by text,
 reinstated_at timestamptz,
 updated_at timestamptz NOT NULL,
 CHECK ((state = 'REINSTATED') = (reinstated_decision_id IS NOT NULL))
);
CREATE OR REPLACE FUNCTION dispatch_rider_account_suspensions_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'Dispatch rider account suspensions cannot be removed'; END $$;
DROP TRIGGER IF EXISTS dispatch_rider_account_suspensions_guard ON dispatch_rider_account_suspensions;
CREATE TRIGGER dispatch_rider_account_suspensions_guard BEFORE DELETE OR TRUNCATE ON dispatch_rider_account_suspensions FOR EACH STATEMENT EXECUTE FUNCTION dispatch_rider_account_suspensions_guard();

-- HQ-approved booking cancellation requests. Install only through the
-- consuming booking owner's normal migration runner; each owner keeps its own
-- copy in its own database. A row is written in the same transaction as the
-- owner's administrative command decision and is then executed, after that
-- transaction commits, through the owner's OWN cancel path (state machine,
-- matching release, escrow refund through payment-wallet's refund process).
-- Nothing here moves money or sets a booking state.
CREATE TABLE IF NOT EXISTS admin_booking_cancellations (
 decision_id uuid PRIMARY KEY,
 subject_kind text NOT NULL CHECK (subject_kind ~ '^[a-z][a-z0-9-]{0,63}$'),
 booking_id text NOT NULL CHECK (length(booking_id) BETWEEN 1 AND 128),
 reason_code text NOT NULL CHECK (reason_code ~ '^[A-Z][A-Z0-9_]{0,63}$'),
 staff_ref text NOT NULL CHECK (length(staff_ref) BETWEEN 1 AND 256),
 approval_id uuid,
 approver_ref text,
 state text NOT NULL DEFAULT 'REQUESTED' CHECK (state IN ('REQUESTED','CANCELLED','REFUSED','FAILED')),
 outcome text NOT NULL DEFAULT '' CHECK (outcome = '' OR outcome ~ '^[A-Z][A-Z0-9_]{0,63}$'),
 attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
 next_attempt_at timestamptz NOT NULL DEFAULT now(),
 lease_until timestamptz,
 requested_at timestamptz NOT NULL,
 finished_at timestamptz,
 updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK ((approval_id IS NULL) = (approver_ref IS NULL)),
 CHECK (approver_ref IS NULL OR approver_ref <> staff_ref),
 CHECK ((state = 'REQUESTED') = (finished_at IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS admin_booking_cancellations_one_open ON admin_booking_cancellations(subject_kind, booking_id) WHERE state = 'REQUESTED';
CREATE INDEX IF NOT EXISTS admin_booking_cancellations_due ON admin_booking_cancellations(next_attempt_at) WHERE state = 'REQUESTED';
CREATE INDEX IF NOT EXISTS admin_booking_cancellations_booking ON admin_booking_cancellations(subject_kind, booking_id, requested_at DESC);
CREATE OR REPLACE FUNCTION admin_booking_cancellations_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP <> 'UPDATE' THEN RAISE EXCEPTION 'admin booking cancellation requests cannot be removed'; END IF;
 IF OLD.state <> 'REQUESTED' THEN RAISE EXCEPTION 'a finished admin booking cancellation request is immutable'; END IF;
 IF NEW.decision_id <> OLD.decision_id OR NEW.subject_kind <> OLD.subject_kind OR NEW.booking_id <> OLD.booking_id
    OR NEW.reason_code <> OLD.reason_code OR NEW.staff_ref <> OLD.staff_ref
    OR NEW.approval_id IS DISTINCT FROM OLD.approval_id OR NEW.approver_ref IS DISTINCT FROM OLD.approver_ref
    OR NEW.requested_at <> OLD.requested_at THEN
  RAISE EXCEPTION 'admin booking cancellation request identity is immutable';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS admin_booking_cancellations_guard ON admin_booking_cancellations;
CREATE TRIGGER admin_booking_cancellations_guard BEFORE UPDATE OR DELETE ON admin_booking_cancellations FOR EACH ROW EXECUTE FUNCTION admin_booking_cancellations_guard();
CREATE OR REPLACE FUNCTION admin_booking_cancellations_no_truncate() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'admin booking cancellation requests cannot be truncated'; END $$;
DROP TRIGGER IF EXISTS admin_booking_cancellations_no_truncate ON admin_booking_cancellations;
CREATE TRIGGER admin_booking_cancellations_no_truncate BEFORE TRUNCATE ON admin_booking_cancellations FOR EACH STATEMENT EXECUTE FUNCTION admin_booking_cancellations_no_truncate();
