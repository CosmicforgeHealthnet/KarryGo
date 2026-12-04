DELETE FROM fleet_partner_service_credentials
WHERE id IN ('svccred_support_dispute_service_v1', 'svccred_verification_compliance_service_v1')
  AND created_by = 'migration_000168';
UPDATE fleet_partner_service_credentials
SET allowed_event_types = '["finance.operation.posted","finance.projection.updated"]'::jsonb
WHERE id = 'svccred_payment_wallet_service_v1';
UPDATE fleet_partner_service_credentials
SET allowed_event_types = COALESCE((SELECT jsonb_agg(value) FROM jsonb_array_elements_text(allowed_event_types) AS value
    WHERE value NOT IN ('provider.availability.changed','provider.verification.changed','vehicle.verification.changed',
        'provider.availability.changed.v1','provider.verification.changed.v1','vehicle.verification.changed.v1')), '[]'::jsonb)
WHERE id IN ('svccred_driver_dispatch_delivery_service_v1','svccred_driver_taxi_service_v1','svccred_driver_hauling_service_v1');
DELETE FROM fleet_partner_finance_projections
WHERE projection_type IN ('WALLET_ENTRY','PROVIDER_ALLOCATION','PROVIDER_SUBWALLET','PROVIDER_WITHDRAWAL');
ALTER TABLE fleet_partner_finance_projections DROP CONSTRAINT IF EXISTS fleet_partner_finance_projections_type_check_v2;
ALTER TABLE fleet_partner_finance_projections
    ADD CONSTRAINT fleet_partner_finance_projections_projection_type_check
    CHECK (projection_type IN ('WALLET','EARNING_ACCOUNT','SUBSCRIPTION','INVOICE','PAYMENT_VERIFICATION','HOLD',
        'COMMISSION','EARNING','SETTLEMENT','REFUND','REVERSAL'));
