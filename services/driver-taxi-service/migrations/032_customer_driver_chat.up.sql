-- Customer-driver chat for taxi rides (communication-service).
--
-- One chat per driver per ride: it opens when a driver takes the ride and
-- closes for good when the ride ends or that driver leaves it. A driver who
-- drops out loses the chat at once; if another driver takes the ride, the
-- customer gets a new chat with them. Fleets' own private jobs have their
-- fleet chat instead and are left out.
--
-- Triggers, so every path that moves a booking (accept, ride lifecycle,
-- cancel, driver drop-out, sweeps) publishes in the same transaction, onto
-- the existing taxi_outbox under the target 'communication-service'. The
-- service delivers them (CommunicationDestination) as communication-service
-- events.
--
-- Additive and off by default: gated per connection by taxi.chat_feed, which
-- the service sets only when TAXI_COMMUNICATION_URL and _SECRET are
-- configured; without it nothing here writes and no version moves.
--
-- chat_version is the chats' event version, advanced once per chat change.
-- Payloads carry ids and fixed labels only: no address, contact or fare.

ALTER TABLE taxi_bookings ADD COLUMN IF NOT EXISTS chat_version BIGINT NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION taxi_chat_feed_enabled() RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT coalesce(current_setting('taxi.chat_feed', true), '') = 'on'
$$;

-- Whether a booking in this state has a live customer-driver chat.
CREATE OR REPLACE FUNCTION taxi_chat_open(status text, provider uuid, source_context text) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT provider IS NOT NULL
     AND source_context IS DISTINCT FROM 'FLEET_PRIVATE_EXECUTION'
     AND status IN ('accepted', 'en_route_pickup', 'arrived_at_pickup', 'pickup_verification_pending', 'in_progress')
$$;

CREATE OR REPLACE FUNCTION taxi_chat_feed_version() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  was_open boolean;
  is_open boolean;
BEGIN
  IF NOT taxi_chat_feed_enabled() THEN
    RETURN NEW;
  END IF;
  was_open := taxi_chat_open(OLD.status, OLD.provider_id, OLD.source_context);
  is_open := taxi_chat_open(NEW.status, NEW.provider_id, NEW.source_context);
  IF was_open <> is_open OR (was_open AND is_open AND OLD.provider_id IS DISTINCT FROM NEW.provider_id) THEN
    NEW.chat_version := OLD.chat_version + 1;
  END IF;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION taxi_chat_feed_publish() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  was_open boolean := false;
  is_open boolean;
  old_provider uuid;
  ref text;
  title text := 'Ride #' || upper(right(replace(NEW.id::text, '-', ''), 6));
BEGIN
  IF NOT taxi_chat_feed_enabled() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    was_open := taxi_chat_open(OLD.status, OLD.provider_id, OLD.source_context);
    old_provider := OLD.provider_id;
  END IF;
  is_open := taxi_chat_open(NEW.status, NEW.provider_id, NEW.source_context);

  -- The driver who had the chat loses it: the ride ended or they left it.
  IF was_open AND (NOT is_open OR old_provider IS DISTINCT FROM NEW.provider_id) THEN
    ref := NEW.id::text || ':' || old_provider::text;
    INSERT INTO taxi_outbox (aggregate_type, aggregate_id, event_type, payload, target, idempotency_key)
    VALUES ('booking', NEW.id, 'communication.thread.closed.v1',
      jsonb_build_object('version', NEW.chat_version, 'body', jsonb_build_object(
        'kind', 'CUSTOMER_DRIVER', 'sourceRef', ref,
        'reason', CASE WHEN NEW.status = 'completed' THEN 'COMPLETED' ELSE 'CANCELLED' END)),
      'communication-service', 'closed:' || ref || ':' || NEW.chat_version::text)
    ON CONFLICT (target, idempotency_key) WHERE idempotency_key <> '' DO NOTHING;
  END IF;

  -- A driver took the ride: their chat with the customer opens.
  IF is_open AND (NOT was_open OR old_provider IS DISTINCT FROM NEW.provider_id) THEN
    ref := NEW.id::text || ':' || NEW.provider_id::text;
    INSERT INTO taxi_outbox (aggregate_type, aggregate_id, event_type, payload, target, idempotency_key)
    VALUES ('booking', NEW.id, 'communication.thread.opened.v1',
      jsonb_build_object('version', NEW.chat_version, 'body', jsonb_build_object(
        'kind', 'CUSTOMER_DRIVER', 'sourceRef', ref, 'title', title,
        'participants', jsonb_build_array(
          jsonb_build_object('slot', 'customer', 'actorType', 'customer', 'actorId', NEW.customer_id::text, 'displayName', 'Customer'),
          jsonb_build_object('slot', 'driver', 'actorType', 'taxi_driver', 'actorId', NEW.provider_id::text, 'displayName', 'Your driver')))),
      'communication-service', 'opened:' || ref || ':' || NEW.chat_version::text)
    ON CONFLICT (target, idempotency_key) WHERE idempotency_key <> '' DO NOTHING;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS taxi_chat_feed_version ON taxi_bookings;
CREATE TRIGGER taxi_chat_feed_version
  BEFORE UPDATE ON taxi_bookings
  FOR EACH ROW EXECUTE FUNCTION taxi_chat_feed_version();

DROP TRIGGER IF EXISTS taxi_chat_feed_publish ON taxi_bookings;
CREATE TRIGGER taxi_chat_feed_publish
  AFTER INSERT OR UPDATE ON taxi_bookings
  FOR EACH ROW EXECUTE FUNCTION taxi_chat_feed_publish();
