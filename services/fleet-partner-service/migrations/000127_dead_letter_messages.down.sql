DROP TRIGGER IF EXISTS trg_fleet_webhook_dead_letter ON fleet_partner_webhook_deliveries;
DROP TRIGGER IF EXISTS trg_fleet_inbox_dead_letter ON fleet_partner_inbox;
DROP TRIGGER IF EXISTS trg_fleet_outbox_dead_letter ON fleet_partner_outbox;
DROP TRIGGER IF EXISTS trg_fleet_jobs_dead_letter ON fleet_partner_jobs;
DROP FUNCTION IF EXISTS fleet_partner_track_dead_letter();
DROP TABLE IF EXISTS fleet_partner_dead_letter_messages;
