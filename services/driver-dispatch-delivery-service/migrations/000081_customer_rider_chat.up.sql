-- Customer-rider chat for dispatch deliveries the customer booked directly
-- (communication-service).
--
-- One chat per rider per booking: it opens when a rider is on the trip and
-- closes for good when the delivery ends or that rider leaves it. A replaced
-- rider loses the chat at once; the customer gets a new chat with the new
-- rider.
--
-- Left out: shop-order deliveries (commerce_missions), whose customer-rider
-- chat Vendor Service opens, and fleets' private jobs
-- (dispatch_private_execution_mappings), which have the fleet chat. Their
-- links can be written after the trip in the same transaction, so the outbox
-- worker checks them when it delivers (after commit) and skips those rows.
-- The triggers run immediately: a deferred trigger would leave pending events
-- that block ALTER TABLE trips in later migrations.
--
-- Rows go onto their own outbox, dispatch_chat_outbox, delivered by the chat
-- outbox worker to communication-service.
--
-- Additive and off by default: dispatch_chat_settings.enabled, which the
-- service sets at startup to whether DISPATCH_COMMUNICATION_URL and _SECRET
-- are configured. Off, nothing here writes and no version moves.
--
-- Payloads carry ids and fixed labels only: no address, contact or fare.

CREATE TABLE IF NOT EXISTS dispatch_chat_settings (
    id BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
    enabled BOOLEAN NOT NULL DEFAULT false
);
INSERT INTO dispatch_chat_settings (id, enabled) VALUES (true, false) ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS dispatch_chat_outbox (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    trip_id UUID NOT NULL,
    event_type TEXT NOT NULL,
    event_version BIGINT NOT NULL CHECK (event_version > 0),
    payload JSONB NOT NULL,
    occurred_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    available_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    attempts INT NOT NULL DEFAULT 0,
    lease_until TIMESTAMPTZ,
    delivered_at TIMESTAMPTZ,
    dead_lettered_at TIMESTAMPTZ,
    last_error TEXT,
    UNIQUE (trip_id, event_version, event_type)
);
CREATE INDEX IF NOT EXISTS idx_dispatch_chat_outbox_due
    ON dispatch_chat_outbox (available_at) WHERE delivered_at IS NULL AND dead_lettered_at IS NULL;

ALTER TABLE trips ADD COLUMN IF NOT EXISTS chat_version BIGINT NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION dispatch_chat_feed_enabled() RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT coalesce((SELECT enabled FROM dispatch_chat_settings WHERE id), false)
$$;

-- Whether a trip in this state has a live customer-rider chat.
CREATE OR REPLACE FUNCTION dispatch_chat_open(status text, provider uuid) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT provider IS NOT NULL
     AND status IN ('assigned', 'en_route_pickup', 'arrived_pickup', 'in_progress', 'proof_submitted')
$$;

CREATE OR REPLACE FUNCTION dispatch_chat_feed_version() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  was_open boolean;
  is_open boolean;
BEGIN
  IF NOT dispatch_chat_feed_enabled() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    -- A trip born with its rider opens its chat at version 1.
    IF dispatch_chat_open(NEW.status, NEW.provider_id) THEN
      NEW.chat_version := 1;
    END IF;
    RETURN NEW;
  END IF;
  was_open := dispatch_chat_open(OLD.status, OLD.provider_id);
  is_open := dispatch_chat_open(NEW.status, NEW.provider_id);
  IF was_open <> is_open OR (was_open AND is_open AND OLD.provider_id IS DISTINCT FROM NEW.provider_id) THEN
    NEW.chat_version := OLD.chat_version + 1;
  END IF;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION dispatch_chat_feed_publish() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  was_open boolean := false;
  is_open boolean;
  old_provider uuid;
  ref text;
  title text := 'Delivery #' || upper(right(replace(NEW.booking_id::text, '-', ''), 6));
BEGIN
  IF NOT dispatch_chat_feed_enabled() THEN
    RETURN NULL;
  END IF;
  IF TG_OP = 'UPDATE' THEN
    was_open := dispatch_chat_open(OLD.status, OLD.provider_id);
    old_provider := OLD.provider_id;
  END IF;
  is_open := dispatch_chat_open(NEW.status, NEW.provider_id);

  -- The rider who had the chat loses it: the delivery ended or they left it.
  IF was_open AND (NOT is_open OR old_provider IS DISTINCT FROM NEW.provider_id) THEN
    ref := NEW.booking_id::text || ':' || old_provider::text;
    INSERT INTO dispatch_chat_outbox (trip_id, event_type, event_version, payload)
    VALUES (NEW.id, 'communication.thread.closed.v1', NEW.chat_version,
      jsonb_build_object('kind', 'CUSTOMER_DRIVER', 'sourceRef', ref,
        'reason', CASE WHEN NEW.status = 'completed' THEN 'COMPLETED' ELSE 'CANCELLED' END))
    ON CONFLICT DO NOTHING;
  END IF;

  -- A rider is on the trip: their chat with the customer opens.
  IF is_open AND (NOT was_open OR old_provider IS DISTINCT FROM NEW.provider_id) THEN
    ref := NEW.booking_id::text || ':' || NEW.provider_id::text;
    INSERT INTO dispatch_chat_outbox (trip_id, event_type, event_version, payload)
    VALUES (NEW.id, 'communication.thread.opened.v1', NEW.chat_version,
      jsonb_build_object('kind', 'CUSTOMER_DRIVER', 'sourceRef', ref, 'title', title,
        'participants', jsonb_build_array(
          jsonb_build_object('slot', 'customer', 'actorType', 'customer', 'actorId', NEW.customer_id::text, 'displayName', 'Customer'),
          jsonb_build_object('slot', 'driver', 'actorType', 'dispatch_rider', 'actorId', NEW.provider_id::text, 'displayName', 'Your rider'))))
    ON CONFLICT DO NOTHING;
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS dispatch_chat_feed_version ON trips;
CREATE TRIGGER dispatch_chat_feed_version
  BEFORE INSERT OR UPDATE ON trips
  FOR EACH ROW EXECUTE FUNCTION dispatch_chat_feed_version();

DROP TRIGGER IF EXISTS dispatch_chat_feed_publish ON trips;
CREATE TRIGGER dispatch_chat_feed_publish
  AFTER INSERT OR UPDATE ON trips
  FOR EACH ROW EXECUTE FUNCTION dispatch_chat_feed_publish();
