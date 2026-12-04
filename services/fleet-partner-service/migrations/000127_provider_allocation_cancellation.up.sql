-- W4 (Section 59): POST /allocations/{id}/cancel.
-- A company allocation that has not yet been handed to payment-wallet-service
-- (DRAFT, PENDING_APPROVAL or APPROVED and not yet claimed) may be cancelled
-- by its requester or by an allocation approver. CANCELLED is terminal and
-- frees the business purpose so a corrected allocation can be requested.
ALTER TABLE fleet_partner_provider_allocation_instructions
    DROP CONSTRAINT IF EXISTS fleet_partner_provider_allocation_instructions_status_check;
ALTER TABLE fleet_partner_provider_allocation_instructions
    ADD CONSTRAINT fleet_partner_provider_allocation_instructions_status_check
    CHECK (status IN ('DRAFT', 'PENDING_APPROVAL', 'APPROVED', 'SUBMISSION_PENDING',
                      'PROCESSING', 'UNKNOWN', 'COMPLETED', 'FAILED_RETRYABLE',
                      'FAILED_PERMANENT', 'REJECTED', 'RECONCILING', 'REVERSED',
                      'DEAD_LETTER', 'CANCELLED'));

ALTER TABLE fleet_partner_provider_allocation_instructions
    ADD COLUMN IF NOT EXISTS cancelled_by text NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS cancelled_at timestamptz,
    ADD COLUMN IF NOT EXISTS cancellation_reason text NOT NULL DEFAULT '';

DROP INDEX IF EXISTS idx_fleet_allocation_instructions_business_purpose;
CREATE UNIQUE INDEX IF NOT EXISTS idx_fleet_allocation_instructions_business_purpose
    ON fleet_partner_provider_allocation_instructions
       (organization_id, provider_membership_id, business_reference_type, business_reference_id, allocation_type)
    WHERE business_reference_type IN ('TRIP', 'ASSIGNMENT')
      AND allocation_type IN ('PER_JOB', 'BONUS')
      AND status NOT IN ('REJECTED', 'FAILED_PERMANENT', 'DEAD_LETTER', 'REVERSED', 'CANCELLED');
