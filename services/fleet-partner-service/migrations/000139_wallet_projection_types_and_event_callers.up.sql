-- SECTION30-CLEANUP-RELEASE: CHECK widening only (projection_type gains WALLET_ENTRY, PROVIDER_ALLOCATION, PROVIDER_SUBWALLET, PROVIDER_WITHDRAWAL); no rows or tables dropped. Rollback deletes only rows of the four new types before restoring the original CHECK.
-- W7 (60-5, 60-2): Fleet projects Wallet's ledger-entry, provider allocation,
-- provider sub-wallet and withdrawal events, accepts platform availability /
-- verification events, and accepts support-dispute-service's case events.

DO $$
DECLARE
    old_check text;
BEGIN
    SELECT con.conname INTO old_check
    FROM pg_constraint con
    JOIN pg_class rel ON rel.oid = con.conrelid
    WHERE rel.relname = 'fleet_partner_finance_projections'
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) ILIKE '%projection_type%'
      AND pg_get_constraintdef(con.oid) ILIKE '%EARNING_ACCOUNT%';
    IF old_check IS NOT NULL THEN
        EXECUTE 'ALTER TABLE fleet_partner_finance_projections DROP CONSTRAINT ' || quote_ident(old_check);
    END IF;
END $$;

ALTER TABLE fleet_partner_finance_projections
    ADD CONSTRAINT fleet_partner_finance_projections_type_check_v2
    CHECK (projection_type IN ('WALLET','EARNING_ACCOUNT','SUBSCRIPTION','INVOICE','PAYMENT_VERIFICATION','HOLD',
        'COMMISSION','EARNING','SETTLEMENT','REFUND','REVERSAL',
        'WALLET_ENTRY','PROVIDER_ALLOCATION','PROVIDER_SUBWALLET','PROVIDER_WITHDRAWAL'));

-- Scoped service credentials (only consulted when
-- FLEET_PARTNER_SERVICE_CREDENTIAL_SCOPING_ENABLED is on): the producers'
-- new event types, and two new callers.
UPDATE fleet_partner_service_credentials
SET allowed_event_types = (
    SELECT jsonb_agg(DISTINCT value) FROM jsonb_array_elements_text(allowed_event_types || '[
        "wallet.entry.posted.v1","wallet.provider_allocation.posted.v1","wallet.provider_allocation.reversed.v1",
        "wallet.provider_subwallet.created.v1","wallet.provider_subwallet.status_changed.v1",
        "wallet.withdrawal.requested.v1","wallet.withdrawal.approved.v1","wallet.withdrawal.rejected.v1",
        "wallet.withdrawal.completed.v1","wallet.withdrawal.failed.v1"]'::jsonb) AS value)
WHERE id = 'svccred_payment_wallet_service_v1' AND jsonb_array_length(allowed_event_types) > 0;

UPDATE fleet_partner_service_credentials
SET allowed_event_types = (
    SELECT jsonb_agg(DISTINCT value) FROM jsonb_array_elements_text(allowed_event_types || '[
        "provider.availability.changed","provider.verification.changed","vehicle.verification.changed",
        "provider.availability.changed.v1","provider.verification.changed.v1","vehicle.verification.changed.v1"]'::jsonb) AS value)
WHERE id IN ('svccred_driver_dispatch_delivery_service_v1','svccred_driver_taxi_service_v1','svccred_driver_hauling_service_v1');

INSERT INTO fleet_partner_service_credentials
    (id, service_name, version, allowed_methods, allowed_route_patterns, allowed_event_types, created_by, version_note)
VALUES
    ('svccred_support_dispute_service_v1', 'support-dispute-service', 1, '["POST"]'::jsonb,
     '["/internal/fleet-partner/v1/support/events"]'::jsonb, '[]'::jsonb,
     'migration_000168', 'W7: support.case.changed relay from support-dispute-service.'),
    ('svccred_verification_compliance_service_v1', 'verification-compliance-service', 1, '["POST"]'::jsonb,
     '["/internal/fleet-partner/v1/platform-events"]'::jsonb,
     '["provider.verification.changed","vehicle.verification.changed","provider.verification.changed.v1","vehicle.verification.changed.v1"]'::jsonb,
     'migration_000168', 'W7: platform verification events.')
ON CONFLICT (service_name, version) DO NOTHING;
