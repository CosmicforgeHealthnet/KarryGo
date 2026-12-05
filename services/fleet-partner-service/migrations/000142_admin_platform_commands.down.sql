ALTER TABLE fleet_partner_admin_investigation_history DROP CONSTRAINT IF EXISTS fleet_partner_admin_investigation_history_action_check_v2;
ALTER TABLE fleet_partner_admin_investigation_history
    ADD CONSTRAINT fleet_partner_admin_investigation_history_action_check
    CHECK (action IN ('OPEN_INVESTIGATION', 'RECORD_FINDING', 'CLOSE_INVESTIGATION')) NOT VALID;
