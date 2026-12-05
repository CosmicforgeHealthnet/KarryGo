-- SECTION30-CLEANUP-RELEASE: CHECK widening only (admin investigation history action gains RESTRICT_ORGANIZATION, LIFT_ORGANIZATION_RESTRICTION, REQUEST_AUDIT_EXPORT); no rows or tables dropped. Rollback restores the original CHECK as NOT VALID because the history is append-only and keeps any rows already written.
-- Corporate Logistics spec 60.7: platform emergency restriction, its lift and
-- an audit export are recorded on the investigation case that justifies them.

DO $$
DECLARE
    old_check text;
BEGIN
    SELECT con.conname INTO old_check
    FROM pg_constraint con
    JOIN pg_class rel ON rel.oid = con.conrelid
    WHERE rel.relname = 'fleet_partner_admin_investigation_history'
      AND con.contype = 'c'
      AND pg_get_constraintdef(con.oid) ILIKE '%OPEN_INVESTIGATION%';
    IF old_check IS NOT NULL THEN
        EXECUTE 'ALTER TABLE fleet_partner_admin_investigation_history DROP CONSTRAINT ' || quote_ident(old_check);
    END IF;
END $$;

ALTER TABLE fleet_partner_admin_investigation_history
    ADD CONSTRAINT fleet_partner_admin_investigation_history_action_check_v2
    CHECK (action IN ('OPEN_INVESTIGATION', 'RECORD_FINDING', 'CLOSE_INVESTIGATION',
        'RESTRICT_ORGANIZATION', 'LIFT_ORGANIZATION_RESTRICTION', 'REQUEST_AUDIT_EXPORT'));
