-- The driver's own photos of each car, from the front, back and side. Taken
-- at signup and when adding a car; the apps draw a generic taxi for cars
-- that have none. Only the photos endpoint writes them, so editing a car's
-- details never touches them.
ALTER TABLE vehicles
  ADD COLUMN IF NOT EXISTS photo_front_url TEXT,
  ADD COLUMN IF NOT EXISTS photo_back_url TEXT,
  ADD COLUMN IF NOT EXISTS photo_side_url TEXT;
