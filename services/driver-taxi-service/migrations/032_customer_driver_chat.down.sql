DROP TRIGGER IF EXISTS taxi_chat_feed_publish ON taxi_bookings;
DROP TRIGGER IF EXISTS taxi_chat_feed_version ON taxi_bookings;
DROP FUNCTION IF EXISTS taxi_chat_feed_publish();
DROP FUNCTION IF EXISTS taxi_chat_feed_version();
DROP FUNCTION IF EXISTS taxi_chat_open(text, uuid, text);
DROP FUNCTION IF EXISTS taxi_chat_feed_enabled();
ALTER TABLE taxi_bookings DROP COLUMN IF EXISTS chat_version;
