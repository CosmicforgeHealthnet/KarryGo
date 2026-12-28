DROP TRIGGER IF EXISTS taxi_chat_feed_version ON taxi_bookings;
CREATE TRIGGER taxi_chat_feed_version
  BEFORE UPDATE ON taxi_bookings
  FOR EACH ROW EXECUTE FUNCTION taxi_chat_feed_version();
