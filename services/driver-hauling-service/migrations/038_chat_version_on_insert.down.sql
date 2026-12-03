DROP TRIGGER IF EXISTS hauling_chat_feed_version ON haulage_bookings;
CREATE TRIGGER hauling_chat_feed_version
  BEFORE UPDATE ON haulage_bookings
  FOR EACH ROW EXECUTE FUNCTION hauling_chat_feed_version();
