DROP TRIGGER IF EXISTS comm_access_log_no_change ON comm_access_log;
DROP FUNCTION IF EXISTS comm_access_log_append_only();
DROP TABLE IF EXISTS comm_access_log;
DROP TABLE IF EXISTS comm_calls;
DROP TABLE IF EXISTS comm_thread_members;
DROP TABLE IF EXISTS comm_threads;
DROP TABLE IF EXISTS comm_identities;
DROP TABLE IF EXISTS communication_service_nonces;
DROP TABLE IF EXISTS communication_inbox;
