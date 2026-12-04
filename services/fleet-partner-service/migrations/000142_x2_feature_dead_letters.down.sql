DO $$
DECLARE
    pair text[];
    pairs text[][] := ARRAY[
        ARRAY['crm_notification', 'fleet_partner_crm_notification_operations'],
        ARRAY['finance_operation', 'fleet_partner_finance_operations'],
        ARRAY['provider_allocation', 'fleet_partner_provider_allocation_instructions'],
        ARRAY['provider_withdrawal', 'fleet_partner_provider_withdrawal_requests'],
        ARRAY['financial_posting', 'fleet_partner_financial_posting_operations'],
        ARRAY['export', 'fleet_partner_export_jobs'],
        ARRAY['import', 'fleet_partner_bulk_imports'],
        ARRAY['document_reconciliation', 'fleet_partner_document_reconciliation_cases'],
        ARRAY['document_deletion', 'fleet_partner_document_deletion_requests'],
        ARRAY['synchronization_case', 'fleet_partner_synchronization_cases'],
        ARRAY['synchronization_projection', 'fleet_partner_synchronization_projections'],
        ARRAY['synchronization_event', 'fleet_partner_synchronization_dead_letters'],
        ARRAY['event_delivery', 'fleet_partner_event_deliveries']
    ];
BEGIN
    FOREACH pair SLICE 1 IN ARRAY pairs LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS %I ON %I', 'trg_x2_dead_letter_' || pair[1], pair[2]);
    END LOOP;
END $$;
DROP FUNCTION IF EXISTS fleet_partner_track_feature_dead_letter();
DROP FUNCTION IF EXISTS fleet_partner_open_feature_dead_letter(text, jsonb, text, text);
DELETE FROM fleet_partner_dead_letter_messages
 WHERE source_type NOT IN ('JOB', 'OUTBOX', 'INBOX', 'WEBHOOK_DELIVERY');
ALTER TABLE fleet_partner_dead_letter_messages DROP CONSTRAINT IF EXISTS fleet_partner_dead_letter_messages_source_type_check_v2;
ALTER TABLE fleet_partner_dead_letter_messages ADD CONSTRAINT fleet_partner_dead_letter_messages_source_type_check
    CHECK (source_type IN ('JOB', 'OUTBOX', 'INBOX', 'WEBHOOK_DELIVERY'));
