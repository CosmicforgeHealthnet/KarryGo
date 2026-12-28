-- 001_shared_outboxes: one table per shared family, in schema platform.
--
-- The taxi, dispatch and hauling modes each created their own copy of these
-- tables from the same shared Go packages (shared/go/outbox, shared/go/events,
-- shared/go/verificationintake). In the combined database each family becomes
-- ONE table in schema platform with a service_line column saying which mode a
-- row belongs to.
--
-- The modes' code is unchanged. In each mode schema the old name becomes a view
-- over the platform table that shows only that mode's rows:
--
--   taxi.referral_outbox = platform.referral_outbox WHERE service_line = 'taxi'
--
-- The views are simple enough for Postgres to write through, so INSERT, UPDATE,
-- DELETE, ON CONFLICT and FOR UPDATE SKIP LOCKED all work as before. WITH CHECK
-- OPTION refuses a write that would land in another mode's rows, and the view's
-- service_line default fills the column in for code that never names it.
--
-- Unique keys:
--   * Extended with service_line, so two modes can never collide on a key.
--     Safe because no code names these keys in ON CONFLICT (...); it uses
--     ON CONFLICT DO NOTHING without a target, which any unique key satisfies.
--   * Kept as they were where code names the key in ON CONFLICT (...), which
--     only works when a unique key has exactly those columns. Those keys
--     already tell the modes apart:
--       customer_movement_emissions (authority, source_ref): authority is the
--         mode (DISPATCH / HAULING).
--       verification_subject_decisions (subject_type, subject_id): the subject
--         type names the mode (TAXI_DRIVER, ...), and subject ids are UUIDs.
--     A collision there would fail the CHECK OPTION, never touch another
--     mode's row silently.
--
-- The old tables are kept, renamed <table>__premerge, until the move is
-- verified, and refuse writes so a late writer fails loudly instead of losing
-- rows. Dropping them is a later migration.
--
-- Changes to these tables now belong in platform/migrations, not in a mode's
-- migrations: a mode migration altering one would find a view. The test
-- TestModeMigrationsLeavePlatformTablesAlone enforces this.
--
-- Every name is schema-qualified, so the connection's search_path does not
-- matter. Applied once by driver-service (DRIVER_PLATFORM_MIGRATION=true) or
-- by scripts/bootstrap_services/driver-local-bootstrap.sh, after the modes'
-- own migrations.

CREATE SCHEMA IF NOT EXISTS platform;

-- A moved table refuses writes: anything still writing to it has a stale
-- reference and must fail, not leave rows the platform table never sees.
CREATE OR REPLACE FUNCTION platform.reject_premerge_write() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION '%.% moved to platform.%; write through the view instead',
    TG_TABLE_SCHEMA, TG_TABLE_NAME, regexp_replace(TG_TABLE_NAME, '__premerge$', '')
    USING ERRCODE = 'object_not_in_prerequisite_state';
END;
$$;

-- The service lines, so a typo cannot create a fourth mode.
CREATE OR REPLACE FUNCTION platform.is_service_line(line text) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$ SELECT line IN ('taxi', 'dispatch', 'hauling') $$;

-- ---------------------------------------------------------------------------
-- referral_outbox (shared/go/outbox; all three modes)
-- ---------------------------------------------------------------------------
CREATE TABLE platform.referral_outbox (
  id text NOT NULL,
  event_type text NOT NULL,
  schema_version integer NOT NULL CHECK (schema_version > 0),
  aggregate_type text NOT NULL,
  aggregate_id text NOT NULL,
  payload jsonb NOT NULL,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'PUBLISHED', 'DEAD_LETTERED')),
  available_at timestamptz NOT NULL DEFAULT now(),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  lease_owner text,
  lease_expires_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  published_at timestamptz,
  last_error_redacted text NOT NULL DEFAULT '',
  service_line text NOT NULL CHECK (platform.is_service_line(service_line)),
  PRIMARY KEY (service_line, id)
);
CREATE INDEX referral_outbox_due_idx ON platform.referral_outbox (service_line, status, available_at) WHERE status = 'PENDING';

-- ---------------------------------------------------------------------------
-- customer_movement_emissions, customer_movement_outbox (shared/go/events;
-- dispatch and hauling: taxi publishes movement through its own taxi_outbox)
-- ---------------------------------------------------------------------------
CREATE TABLE platform.customer_movement_emissions (
  authority text NOT NULL,
  source_ref text NOT NULL,
  state text NOT NULL,
  fingerprint text NOT NULL,
  source_version bigint NOT NULL CHECK (source_version >= 1),
  emitted_at timestamptz NOT NULL DEFAULT now(),
  service_line text NOT NULL CHECK (platform.is_service_line(service_line)),
  PRIMARY KEY (authority, source_ref)
);

-- One sequence for both modes, so ids are unique across them. Rows moved in
-- get new ids, in their old order within each mode; nothing outside the table
-- refers to an id (the event id is what leaves the service).
CREATE TABLE platform.customer_movement_outbox (
  id bigserial NOT NULL,
  event_id text NOT NULL,
  authority text NOT NULL,
  source_ref text NOT NULL,
  source_version bigint NOT NULL CHECK (source_version >= 1),
  payload jsonb NOT NULL,
  status text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'DELIVERED', 'DEAD')),
  attempts integer NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  leased_until timestamptz,
  leased_by text,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  delivered_at timestamptz,
  service_line text NOT NULL CHECK (platform.is_service_line(service_line)),
  PRIMARY KEY (service_line, id),
  UNIQUE (service_line, event_id)
);
CREATE INDEX idx_customer_movement_outbox_claimable ON platform.customer_movement_outbox (service_line, next_attempt_at) WHERE status = 'PENDING';
CREATE INDEX idx_customer_movement_outbox_reconcile ON platform.customer_movement_outbox (service_line, source_ref, source_version DESC, id DESC);

-- ---------------------------------------------------------------------------
-- verification_* (shared/go/verificationintake; all three modes)
-- ---------------------------------------------------------------------------
CREATE TABLE platform.verification_decision_inbox (
  event_id text NOT NULL,
  case_id text NOT NULL,
  subject_type text NOT NULL,
  subject_id text NOT NULL,
  decision text NOT NULL,
  source_version bigint NOT NULL,
  outcome text NOT NULL,
  received_at timestamptz NOT NULL DEFAULT now(),
  service_line text NOT NULL CHECK (platform.is_service_line(service_line)),
  PRIMARY KEY (service_line, event_id)
);

CREATE TABLE platform.verification_intake_outbox (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  idempotency_key text NOT NULL,
  subject_type text NOT NULL,
  subject_id text NOT NULL,
  submission_ref text NOT NULL,
  payload jsonb NOT NULL,
  delivery_status text NOT NULL DEFAULT 'PENDING' CHECK (delivery_status IN ('PENDING', 'FAILED', 'DELIVERED', 'DEAD_LETTER')),
  attempts integer NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  lease_owner text,
  lease_expires_at timestamptz,
  last_error text,
  case_id text,
  delivered_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  service_line text NOT NULL CHECK (platform.is_service_line(service_line)),
  PRIMARY KEY (service_line, id),
  UNIQUE (service_line, idempotency_key),
  UNIQUE (service_line, subject_type, subject_id, submission_ref)
);
CREATE INDEX verification_intake_outbox_due_idx ON platform.verification_intake_outbox (service_line, delivery_status, next_attempt_at) WHERE delivery_status IN ('PENDING', 'FAILED');

CREATE TABLE platform.verification_notice_outbox (
  event_id text NOT NULL,
  provider_id text NOT NULL,
  subject_type text NOT NULL,
  decision text NOT NULL,
  attempts integer NOT NULL DEFAULT 0,
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  sent_at timestamptz,
  service_line text NOT NULL CHECK (platform.is_service_line(service_line)),
  PRIMARY KEY (service_line, event_id),
  FOREIGN KEY (service_line, event_id) REFERENCES platform.verification_decision_inbox (service_line, event_id)
);
CREATE INDEX verification_notice_due ON platform.verification_notice_outbox (service_line, next_attempt_at, event_id) WHERE sent_at IS NULL;

CREATE TABLE platform.verification_subject_decisions (
  subject_type text NOT NULL,
  subject_id text NOT NULL,
  case_id text NOT NULL,
  source_version bigint NOT NULL,
  decision text NOT NULL,
  status text NOT NULL,
  reason_code text,
  decided_at timestamptz NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  service_line text NOT NULL CHECK (platform.is_service_line(service_line)),
  PRIMARY KEY (subject_type, subject_id)
);

-- ---------------------------------------------------------------------------
-- Move each mode's rows in and put the view in place of its table.
-- ---------------------------------------------------------------------------
-- move_to_platform(mode, table, columns, order): locks the mode's table, copies
-- its rows into platform.<table> with service_line = mode, renames it to
-- <table>__premerge (refusing writes from now on) and creates the view.
-- columns is the table's column list, in its original order; ordering is the
-- copy order (it matters only where the platform assigns new ids).
CREATE OR REPLACE FUNCTION platform.move_to_platform(mode text, tbl text, cols text, copy_cols text, ordering text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF to_regclass(format('%I.%I', mode, tbl)) IS NULL THEN
    RAISE EXCEPTION 'platform move: %.% does not exist; apply the % migrations first', mode, tbl, mode;
  END IF;
  EXECUTE format('LOCK TABLE %I.%I IN ACCESS EXCLUSIVE MODE', mode, tbl);
  EXECUTE format('INSERT INTO platform.%I (%s, service_line) SELECT %s, %L FROM %I.%I ORDER BY %s',
                 tbl, copy_cols, copy_cols, mode, mode, tbl, ordering);
  EXECUTE format('ALTER TABLE %I.%I RENAME TO %I', mode, tbl, tbl || '__premerge');
  EXECUTE format('CREATE TRIGGER reject_premerge_write BEFORE INSERT OR UPDATE OR DELETE ON %I.%I FOR EACH ROW EXECUTE FUNCTION platform.reject_premerge_write()',
                 mode, tbl || '__premerge');
  EXECUTE format('CREATE VIEW %I.%I AS SELECT %s, service_line FROM platform.%I WHERE service_line = %L WITH CASCADED CHECK OPTION',
                 mode, tbl, cols, tbl, mode);
  EXECUTE format('ALTER VIEW %I.%I ALTER COLUMN service_line SET DEFAULT %L', mode, tbl, mode);
  EXECUTE format('COMMENT ON VIEW %I.%I IS %L', mode, tbl,
                 format('%s rows of platform.%s (driver-service platform migration 001)', mode, tbl));
END;
$$;

DO $$
DECLARE
  mode text;
  referral_cols constant text := 'id, event_type, schema_version, aggregate_type, aggregate_id, payload, status, available_at, attempts, lease_owner, lease_expires_at, created_at, published_at, last_error_redacted';
  emission_cols constant text := 'authority, source_ref, state, fingerprint, source_version, emitted_at';
  movement_cols constant text := 'id, event_id, authority, source_ref, source_version, payload, status, attempts, next_attempt_at, leased_until, leased_by, last_error, created_at, delivered_at';
  movement_copy constant text := 'event_id, authority, source_ref, source_version, payload, status, attempts, next_attempt_at, leased_until, leased_by, last_error, created_at, delivered_at';
  inbox_cols constant text := 'event_id, case_id, subject_type, subject_id, decision, source_version, outcome, received_at';
  intake_cols constant text := 'id, idempotency_key, subject_type, subject_id, submission_ref, payload, delivery_status, attempts, next_attempt_at, lease_owner, lease_expires_at, last_error, case_id, delivered_at, created_at, updated_at';
  notice_cols constant text := 'event_id, provider_id, subject_type, decision, attempts, next_attempt_at, sent_at';
  decision_cols constant text := 'subject_type, subject_id, case_id, source_version, decision, status, reason_code, decided_at, updated_at';
BEGIN
  FOREACH mode IN ARRAY ARRAY['taxi', 'dispatch', 'hauling'] LOOP
    PERFORM platform.move_to_platform(mode, 'referral_outbox', referral_cols, referral_cols, 'created_at, id');
    -- The inbox before its notices: the notices' foreign key needs it.
    PERFORM platform.move_to_platform(mode, 'verification_decision_inbox', inbox_cols, inbox_cols, 'received_at, event_id');
    PERFORM platform.move_to_platform(mode, 'verification_notice_outbox', notice_cols, notice_cols, 'event_id');
    PERFORM platform.move_to_platform(mode, 'verification_intake_outbox', intake_cols, intake_cols, 'created_at, id');
    PERFORM platform.move_to_platform(mode, 'verification_subject_decisions', decision_cols, decision_cols, 'subject_type, subject_id');
  END LOOP;
  FOREACH mode IN ARRAY ARRAY['dispatch', 'hauling'] LOOP
    PERFORM platform.move_to_platform(mode, 'customer_movement_emissions', emission_cols, emission_cols, 'authority, source_ref');
    PERFORM platform.move_to_platform(mode, 'customer_movement_outbox', movement_cols, movement_copy, 'id');
  END LOOP;
END;
$$;

DROP FUNCTION platform.move_to_platform(text, text, text, text, text);
