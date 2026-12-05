DROP TRIGGER IF EXISTS hauling_chat_feed_publish ON haulage_bookings;
DROP TRIGGER IF EXISTS hauling_chat_feed_version ON haulage_bookings;
DROP FUNCTION IF EXISTS hauling_chat_feed_publish();
DROP FUNCTION IF EXISTS hauling_chat_feed_version();
DROP FUNCTION IF EXISTS hauling_chat_open(text, uuid);
DROP FUNCTION IF EXISTS hauling_chat_feed_enabled();
ALTER TABLE haulage_bookings DROP COLUMN IF EXISTS chat_version;
