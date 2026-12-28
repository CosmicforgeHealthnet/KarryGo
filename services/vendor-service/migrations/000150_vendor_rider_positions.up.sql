-- The latest position of a vendor's own rider on a delivery, sent by the rider
-- app, so the customer can follow the delivery on a map. One row per mission;
-- each report replaces the last.
CREATE TABLE IF NOT EXISTS commerce_vendor_rider_positions (
    vendor_mission_id text PRIMARY KEY REFERENCES commerce_vendor_missions (id) ON DELETE CASCADE,
    business_id       text NOT NULL,
    staff_id          text NOT NULL,
    latitude          double precision NOT NULL CHECK (latitude BETWEEN -90 AND 90),
    longitude         double precision NOT NULL CHECK (longitude BETWEEN -180 AND 180),
    accuracy_m        double precision CHECK (accuracy_m >= 0),
    heading           double precision CHECK (heading >= 0 AND heading <= 360),
    recorded_at       timestamptz NOT NULL DEFAULT now()
);
