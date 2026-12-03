-- Cancelled instructions were never submitted to Wallet; REJECTED is the
-- closest pre-W4 terminal state and keeps the rows valid under the old CHECK.
UPDATE fleet_partner_provider_allocation_instructions SET status = 'REJECTED' WHERE status = 'CANCELLED';
DROP INDEX IF EXISTS idx_fleet_allocation_instructions_business_purpose;
CREATE UNIQUE INDEX IF NOT EXISTS idx_fleet_allocation_instructions_business_purpose
    ON fleet_partner_provider_allocation_instructions
       (organization_id, provider_membership_id, business_reference_type, business_reference_id, allocation_type)
    WHERE business_reference_type IN ('TRIP', 'ASSIGNMENT')
      AND allocation_type IN ('PER_JOB', 'BONUS')
      AND status NOT IN ('REJECTED', 'FAILED_PERMANENT', 'DEAD_LETTER', 'REVERSED');
ALTER TABLE fleet_partner_provider_allocation_instructions
    DROP COLUMN IF EXISTS cancellation_reason,
    DROP COLUMN IF EXISTS cancelled_at,
    DROP COLUMN IF EXISTS cancelled_by;
ALTER TABLE fleet_partner_provider_allocation_instructions
    DROP CONSTRAINT IF EXISTS fleet_partner_provider_allocation_instructions_status_check;
ALTER TABLE fleet_partner_provider_allocation_instructions
    ADD CONSTRAINT fleet_partner_provider_allocation_instructions_status_check
    CHECK (status IN ('DRAFT', 'PENDING_APPROVAL', 'APPROVED', 'SUBMISSION_PENDING',
                      'PROCESSING', 'UNKNOWN', 'COMPLETED', 'FAILED_RETRYABLE',
                      'FAILED_PERMANENT', 'REJECTED', 'RECONCILING', 'REVERSED',
                      'DEAD_LETTER'));
