-- Undo 001_shared_outboxes: each mode gets its own table back, with every row
-- the platform table holds for it now, including rows written and changes
-- made after the move (an outbox row published since then stays published).
--
-- Each mode's table is the <table>__premerge copy, emptied and refilled from
-- the platform table, so nothing written before the move is lost either. Ids
-- are the platform's: unique within each mode, and each mode's sequence is
-- moved past them.

CREATE OR REPLACE FUNCTION platform.move_back(mode text, tbl text, cols text, ordering text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF to_regclass(format('%I.%I', mode, tbl || '__premerge')) IS NULL THEN
    RAISE EXCEPTION 'platform move back: %.%__premerge is missing; it was dropped, so this cannot be undone', mode, tbl;
  END IF;
  EXECUTE format('LOCK TABLE platform.%I IN ACCESS EXCLUSIVE MODE', tbl);
  EXECUTE format('DROP VIEW %I.%I', mode, tbl);
  EXECUTE format('DROP TRIGGER reject_premerge_write ON %I.%I', mode, tbl || '__premerge');
  EXECUTE format('ALTER TABLE %I.%I RENAME TO %I', mode, tbl || '__premerge', tbl);
  EXECUTE format('DELETE FROM %I.%I', mode, tbl);
  EXECUTE format('INSERT INTO %I.%I (%s) SELECT %s FROM platform.%I WHERE service_line = %L ORDER BY %s',
                 mode, tbl, cols, cols, tbl, mode, ordering);
END;
$$;

DO $$
DECLARE
  mode text;
  seq text;
BEGIN
  FOREACH mode IN ARRAY ARRAY['dispatch', 'hauling'] LOOP
    PERFORM platform.move_back(mode, 'customer_movement_outbox', 'id, event_id, authority, source_ref, source_version, payload, status, attempts, next_attempt_at, leased_until, leased_by, last_error, created_at, delivered_at', 'id');
    seq := pg_get_serial_sequence(format('%I.customer_movement_outbox', mode), 'id');
    IF seq IS NOT NULL THEN
      EXECUTE format('SELECT setval(%L, GREATEST((SELECT COALESCE(max(id), 0) FROM %I.customer_movement_outbox), 1), (SELECT count(*) > 0 FROM %I.customer_movement_outbox))', seq, mode, mode);
    END IF;
    PERFORM platform.move_back(mode, 'customer_movement_emissions', 'authority, source_ref, state, fingerprint, source_version, emitted_at', 'authority, source_ref');
  END LOOP;
  FOREACH mode IN ARRAY ARRAY['taxi', 'dispatch', 'hauling'] LOOP
    PERFORM platform.move_back(mode, 'verification_subject_decisions', 'subject_type, subject_id, case_id, source_version, decision, status, reason_code, decided_at, updated_at', 'subject_type, subject_id');
    PERFORM platform.move_back(mode, 'verification_intake_outbox', 'id, idempotency_key, subject_type, subject_id, submission_ref, payload, delivery_status, attempts, next_attempt_at, lease_owner, lease_expires_at, last_error, case_id, delivered_at, created_at, updated_at', 'created_at, id');
    -- Notices before their inbox: the notices' foreign key points at it.
    -- move_back empties a table before refilling it, so the notices are
    -- emptied first and refilled after the inbox.
    EXECUTE format('DROP VIEW %I.verification_notice_outbox', mode);
    EXECUTE format('DROP TRIGGER reject_premerge_write ON %I.verification_notice_outbox__premerge', mode);
    EXECUTE format('ALTER TABLE %I.verification_notice_outbox__premerge RENAME TO verification_notice_outbox', mode);
    EXECUTE format('DELETE FROM %I.verification_notice_outbox', mode);
    PERFORM platform.move_back(mode, 'verification_decision_inbox', 'event_id, case_id, subject_type, subject_id, decision, source_version, outcome, received_at', 'received_at, event_id');
    EXECUTE format('INSERT INTO %I.verification_notice_outbox (event_id, provider_id, subject_type, decision, attempts, next_attempt_at, sent_at) SELECT event_id, provider_id, subject_type, decision, attempts, next_attempt_at, sent_at FROM platform.verification_notice_outbox WHERE service_line = %L ORDER BY event_id', mode, mode);
    PERFORM platform.move_back(mode, 'referral_outbox', 'id, event_type, schema_version, aggregate_type, aggregate_id, payload, status, available_at, attempts, lease_owner, lease_expires_at, created_at, published_at, last_error_redacted', 'created_at, id');
  END LOOP;
END;
$$;

DROP FUNCTION platform.move_back(text, text, text, text);
DROP TABLE platform.verification_notice_outbox;
DROP TABLE platform.verification_decision_inbox;
DROP TABLE platform.verification_intake_outbox;
DROP TABLE platform.verification_subject_decisions;
DROP TABLE platform.customer_movement_outbox;
DROP TABLE platform.customer_movement_emissions;
DROP TABLE platform.referral_outbox;
DROP FUNCTION platform.reject_premerge_write();
DROP FUNCTION platform.is_service_line(text);
