-- Reverses 012_fleet_support_case_outbox.sql. Run by hand, deliberately.
DROP TRIGGER IF EXISTS support_fleet_case_event_emit ON complaints;
DROP FUNCTION IF EXISTS support_emit_fleet_case_event();
DROP TABLE IF EXISTS support_fleet_case_outbox;
