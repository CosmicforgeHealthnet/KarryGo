-- Customer-driver chat for hauling bookings (communication-service).
--
-- One chat per driver per booking: it opens when a driver takes the booking
-- and closes for good when the haul is delivered or cancelled, or that driver
-- leaves it. A driver who drops out loses the chat at once; if another driver
-- takes the booking, the customer gets a new chat with them.
--
-- Fleets' own private jobs (hauling_private_execution_mappings) have their
-- fleet chat instead and are left out. Their booking row is written before
-- the mapping in the same transaction, so the publish trigger is DEFERRED to
-- commit, when the mapping is visible.
--
-- Rows go onto the existing hauling_domain_outbox under the target
-- 'communication-service', delivered by the chat outbox worker.
--
-- Additive and off by default: gated per connection by hauling.chat_feed,
-- which the service sets only when HAULING_COMMUNICATION_URL and _SECRET are
-- configured; without it nothing here writes and no version moves.
--
-- chat_version is the chats' event version, advanced once per chat change.
-- Payloads carry ids and fixed labels only: no address, contact or fare.

ALTER TABLE haulage_bookings ADD COLUMN IF NOT EXISTS chat_version BIGINT NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION hauling_chat_feed_enabled() RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT coalesce(current_setting('hauling.chat_feed', true), '') = 'on'
$$;

-- Whether a booking in this state has a live customer-driver chat.
CREATE OR REPLACE FUNCTION hauling_chat_open(status text, provider uuid) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT provider IS NOT NULL
     AND status IN ('accepted', 'en_route_pickup', 'arrived_at_pickup', 'picked_up', 'en_route_delivery')
$$;

CREATE OR REPLACE FUNCTION hauling_chat_feed_version() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  was_open boolean;
  is_open boolean;
BEGIN
  IF NOT hauling_chat_feed_enabled() THEN
    RETURN NEW;
  END IF;
  was_open := hauling_chat_open(OLD.status, OLD.provider_id);
  is_open := hauling_chat_open(NEW.status, NEW.provider_id);
  IF was_open <> is_open OR (was_open AND is_open AND OLD.provider_id IS DISTINCT FROM NEW.provider_id) THEN
    NEW.chat_version := OLD.chat_version + 1;
  END IF;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION hauling_chat_feed_publish() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  was_open boolean := false;
  is_open boolean;
  old_provider uuid;
  ref text;
  title text := 'Haul #' || upper(right(replace(NEW.id::text, '-', ''), 6));
BEGIN
  IF NOT hauling_chat_feed_enabled() THEN
    RETURN NULL;
  END IF;
  -- A fleet's private job: the fleet chat covers it.
  IF EXISTS (SELECT 1 FROM hauling_private_execution_mappings WHERE canonical_booking_id = NEW.id) THEN
    RETURN NULL;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    was_open := hauling_chat_open(OLD.status, OLD.provider_id);
    old_provider := OLD.provider_id;
  END IF;
  is_open := hauling_chat_open(NEW.status, NEW.provider_id);

  -- The driver who had the chat loses it: the haul ended or they left it.
  IF was_open AND (NOT is_open OR old_provider IS DISTINCT FROM NEW.provider_id) THEN
    ref := NEW.id::text || ':' || old_provider::text;
    INSERT INTO hauling_domain_outbox (aggregate_type, aggregate_id, event_type, event_version, payload, target)
    VALUES ('CHAT', NEW.id, 'communication.thread.closed.v1', NEW.chat_version,
      jsonb_build_object('kind', 'CUSTOMER_DRIVER', 'sourceRef', ref,
        'reason', CASE WHEN NEW.status IN ('delivered', 'completed') THEN 'COMPLETED' ELSE 'CANCELLED' END),
      'communication-service')
    ON CONFLICT DO NOTHING;
  END IF;

  -- A driver took the booking: their chat with the customer opens.
  IF is_open AND (NOT was_open OR old_provider IS DISTINCT FROM NEW.provider_id) THEN
    ref := NEW.id::text || ':' || NEW.provider_id::text;
    INSERT INTO hauling_domain_outbox (aggregate_type, aggregate_id, event_type, event_version, payload, target)
    VALUES ('CHAT', NEW.id, 'communication.thread.opened.v1', NEW.chat_version,
      jsonb_build_object('kind', 'CUSTOMER_DRIVER', 'sourceRef', ref, 'title', title,
        'participants', jsonb_build_array(
          jsonb_build_object('slot', 'customer', 'actorType', 'customer', 'actorId', NEW.customer_id::text, 'displayName', 'Customer'),
          jsonb_build_object('slot', 'driver', 'actorType', 'truck_driver', 'actorId', NEW.provider_id::text, 'displayName', 'Your driver'))),
      'communication-service')
    ON CONFLICT DO NOTHING;
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS hauling_chat_feed_version ON haulage_bookings;
CREATE TRIGGER hauling_chat_feed_version
  BEFORE UPDATE ON haulage_bookings
  FOR EACH ROW EXECUTE FUNCTION hauling_chat_feed_version();

DROP TRIGGER IF EXISTS hauling_chat_feed_publish ON haulage_bookings;
CREATE CONSTRAINT TRIGGER hauling_chat_feed_publish
  AFTER INSERT OR UPDATE ON haulage_bookings
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION hauling_chat_feed_publish();
