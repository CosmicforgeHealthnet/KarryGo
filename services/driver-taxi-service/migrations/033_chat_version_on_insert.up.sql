-- A booking created already assigned to a driver opens its chat from the
-- insert, so its first chat version must be 1 there too (communication-service
-- refuses version 0).

CREATE OR REPLACE FUNCTION taxi_chat_feed_version() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  was_open boolean := false;
  is_open boolean;
BEGIN
  IF NOT taxi_chat_feed_enabled() THEN
    RETURN NEW;
  END IF;
  is_open := taxi_chat_open(NEW.status, NEW.provider_id, NEW.source_context);
  IF TG_OP = 'INSERT' THEN
    IF is_open THEN
      NEW.chat_version := 1;
    END IF;
    RETURN NEW;
  END IF;
  was_open := taxi_chat_open(OLD.status, OLD.provider_id, OLD.source_context);
  IF was_open <> is_open OR (was_open AND is_open AND OLD.provider_id IS DISTINCT FROM NEW.provider_id) THEN
    NEW.chat_version := OLD.chat_version + 1;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS taxi_chat_feed_version ON taxi_bookings;
CREATE TRIGGER taxi_chat_feed_version
  BEFORE INSERT OR UPDATE ON taxi_bookings
  FOR EACH ROW EXECUTE FUNCTION taxi_chat_feed_version();
