-- X2 / spec 57.7: feature-specific dead letters join the generic register.
--
-- 000126 mirrors jobs, outbox, inbox and webhook deliveries into
-- fleet_partner_dead_letter_messages. Features with their own durable
-- operation tables have their own terminal-failure states, which were
-- invisible to an operator looking at the register. This migration mirrors
-- them with the same approach: a trigger opens an entry when a row ENTERS
-- one of its table's terminal-failure states, refreshes it while the row
-- moves between two such states, and resolves it automatically when a
-- replay (or any other path) takes the row out of them. payload_redacted
-- keeps identifiers only, chosen per table below; never a payload, a note,
-- a recipient or a bank destination.
ALTER TABLE fleet_partner_dead_letter_messages DROP CONSTRAINT IF EXISTS fleet_partner_dead_letter_messages_source_type_check;
ALTER TABLE fleet_partner_dead_letter_messages ADD CONSTRAINT fleet_partner_dead_letter_messages_source_type_check_v2
    CHECK (source_type IN ('JOB', 'OUTBOX', 'INBOX', 'WEBHOOK_DELIVERY',
        'CRM_NOTIFICATION', 'FINANCE_OPERATION', 'PROVIDER_ALLOCATION', 'PROVIDER_WITHDRAWAL', 'FINANCIAL_POSTING',
        'EXPORT', 'IMPORT', 'DOCUMENT_RECONCILIATION', 'DOCUMENT_DELETION',
        'SYNCHRONIZATION_CASE', 'SYNCHRONIZATION_PROJECTION', 'SYNCHRONIZATION_EVENT', 'EVENT_DELIVERY'));

-- Builds and opens (or refreshes) one entry from a source row. Shared by the
-- trigger and the one-time backfill below so both record identical shapes.
CREATE OR REPLACE FUNCTION fleet_partner_open_feature_dead_letter(
    p_source text, p_rec jsonb, p_category_column text, p_payload_columns text) RETURNS void AS $$
DECLARE
    payload jsonb := '{}'::jsonb;
    col     text;
    err     text;
BEGIN
    FOREACH col IN ARRAY string_to_array(p_payload_columns, ',') LOOP
        IF p_rec ? col THEN
            payload := payload || jsonb_build_object(col, p_rec->col);
        END IF;
    END LOOP;
    err := COALESCE(NULLIF(p_rec->>'safe_error_code', ''), NULLIF(p_rec->>'last_safe_error_code', ''),
        NULLIF(p_rec->>'last_error_code', ''), NULLIF(p_rec->>'last_error_redacted', ''), NULLIF(p_rec->>'error_code', ''), '');
    INSERT INTO fleet_partner_dead_letter_messages
        (id, source_type, source_id, organization_id, category, payload_redacted, error_code, attempts)
    VALUES ('dlq_' || md5(p_source || ':' || (p_rec->>'id') || ':' || clock_timestamp()::text),
            p_source, p_rec->>'id', p_rec->>'organization_id',
            COALESCE(NULLIF(p_rec->>p_category_column, ''), lower(p_source)), payload, left(err, 200),
            GREATEST(COALESCE((p_rec->>'attempts')::integer, 0), 0))
    ON CONFLICT (source_type, source_id) WHERE resolved_at IS NULL DO UPDATE
        SET last_failed_at = now(), error_code = EXCLUDED.error_code, attempts = EXCLUDED.attempts,
            payload_redacted = EXCLUDED.payload_redacted;
END;
$$ LANGUAGE plpgsql;

-- TG_ARGV: 0 source type; 1 status column; 2 terminal-failure statuses
-- (comma separated); 3 category column; 4 payload columns (comma separated).
CREATE OR REPLACE FUNCTION fleet_partner_track_feature_dead_letter() RETURNS trigger AS $$
DECLARE
    rec      jsonb := to_jsonb(NEW);
    dead     text[] := string_to_array(TG_ARGV[2], ',');
    is_dead  boolean := COALESCE(rec->>TG_ARGV[1] = ANY (dead), false);
    was_dead boolean := TG_OP = 'UPDATE' AND COALESCE(to_jsonb(OLD)->>TG_ARGV[1] = ANY (dead), false);
BEGIN
    IF is_dead AND (NOT was_dead OR to_jsonb(OLD)->>TG_ARGV[1] IS DISTINCT FROM rec->>TG_ARGV[1]) THEN
        PERFORM fleet_partner_open_feature_dead_letter(TG_ARGV[0], rec, TG_ARGV[3], TG_ARGV[4]);
    -- (Statement kept on the ELSIF line: it runs per row inside the trigger,
    -- it is not a migration-time data rewrite.)
    ELSIF was_dead AND NOT is_dead THEN UPDATE fleet_partner_dead_letter_messages
        SET resolved_at = now(), resolved_by = 'system',
            resolution_note = 'Replayed: left dead-letter state as ' || COALESCE(rec->>TG_ARGV[1], 'unknown')
        WHERE source_type = TG_ARGV[0] AND source_id = rec->>'id' AND resolved_at IS NULL;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DO $$
DECLARE
    cfg text[];
    configs text[][] := ARRAY[
        ARRAY['CRM_NOTIFICATION', 'fleet_partner_crm_notification_operations', 'status', 'FAILED_PERMANENT,DEAD_LETTER',
              'intent_type', 'subject_type,subject_id,intent_type,channel,correlation_id'],
        ARRAY['FINANCE_OPERATION', 'fleet_partner_finance_operations', 'status', 'PERMANENT_FAILURE,DEAD_LETTER',
              'operation_type', 'subject_type,subject_id,operation_type,wallet_reference,correlation_id'],
        ARRAY['PROVIDER_ALLOCATION', 'fleet_partner_provider_allocation_instructions', 'status', 'FAILED_PERMANENT,DEAD_LETTER',
              'allocation_type', 'provider_membership_id,allocation_type,amount_minor,currency,business_reference_type,business_reference_id,finance_operation_id,correlation_id'],
        ARRAY['PROVIDER_WITHDRAWAL', 'fleet_partner_provider_withdrawal_requests', 'status', 'FAILED_PERMANENT,DEAD_LETTER',
              'policy_mode', 'provider_membership_id,amount_minor,currency,policy_mode,finance_operation_id,correlation_id'],
        ARRAY['FINANCIAL_POSTING', 'fleet_partner_financial_posting_operations', 'status', 'FAILED,DEAD_LETTERED',
              'operation_type', 'record_type,record_id,operation_type,external_operation_reference,source_version'],
        ARRAY['EXPORT', 'fleet_partner_export_jobs', 'status', 'DEAD_LETTER',
              'export_type', 'export_type,format,branch_id,row_count'],
        ARRAY['IMPORT', 'fleet_partner_bulk_imports', 'status', 'DEAD_LETTER',
              'import_type', 'import_type,engine,mode,branch_id,total_rows,failed_rows'],
        ARRAY['DOCUMENT_RECONCILIATION', 'fleet_partner_document_reconciliation_cases', 'status', 'DEAD_LETTERED',
              'reason', 'document_id,media_object_id,reason,correlation_id'],
        ARRAY['DOCUMENT_DELETION', 'fleet_partner_document_deletion_requests', 'status', 'DEAD_LETTERED',
              '', 'document_id,media_object_id,correlation_id'],
        ARRAY['SYNCHRONIZATION_CASE', 'fleet_partner_synchronization_cases', 'status', 'DEAD_LETTER',
              'reason', 'projection_id,reason'],
        ARRAY['SYNCHRONIZATION_PROJECTION', 'fleet_partner_synchronization_projections', 'reconciliation_status', 'DEAD_LETTER',
              'projection_type', 'projection_type,source_service,subject_reference,source_version,gap_conflict_state'],
        ARRAY['SYNCHRONIZATION_EVENT', 'fleet_partner_synchronization_dead_letters', 'status', 'OPEN',
              'event_type', 'source_service,event_id,event_type,source_version,payload_hash'],
        ARRAY['EVENT_DELIVERY', 'fleet_partner_event_deliveries', 'status', 'DEAD_LETTERED',
              'event_type', 'consumer,event_id,event_type,aggregate_type,aggregate_id,aggregate_version,last_status_code']
    ];
BEGIN
    FOREACH cfg SLICE 1 IN ARRAY configs LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_x2_dead_letter_' || lower(cfg[1]), cfg[2]);
        EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE OF %I ON %I FOR EACH ROW EXECUTE FUNCTION fleet_partner_track_feature_dead_letter(%L, %L, %L, %L, %L)',
            'trg_x2_dead_letter_' || lower(cfg[1]), cfg[3], cfg[2], cfg[1], cfg[3], cfg[4], cfg[5], cfg[6]);
        -- Rows already in a terminal-failure state enter the register open.
        EXECUTE format('SELECT fleet_partner_open_feature_dead_letter(%L, to_jsonb(t), %L, %L) FROM %I t WHERE t.%I = ANY (string_to_array(%L, '',''))',
            cfg[1], cfg[5], cfg[6], cfg[2], cfg[3], cfg[4]);
    END LOOP;
END $$;
