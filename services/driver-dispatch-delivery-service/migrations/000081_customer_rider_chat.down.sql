DROP TRIGGER IF EXISTS dispatch_chat_feed_publish ON trips;
DROP TRIGGER IF EXISTS dispatch_chat_feed_version ON trips;
DROP FUNCTION IF EXISTS dispatch_chat_feed_publish();
DROP FUNCTION IF EXISTS dispatch_chat_feed_version();
DROP FUNCTION IF EXISTS dispatch_chat_open(text, uuid);
DROP FUNCTION IF EXISTS dispatch_chat_feed_enabled();
ALTER TABLE trips DROP COLUMN IF EXISTS chat_version;
DROP TABLE IF EXISTS dispatch_chat_outbox;
DROP TABLE IF EXISTS dispatch_chat_settings;
