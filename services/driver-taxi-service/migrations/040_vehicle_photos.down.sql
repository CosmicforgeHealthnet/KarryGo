ALTER TABLE vehicles
  DROP COLUMN IF EXISTS photo_front_url,
  DROP COLUMN IF EXISTS photo_back_url,
  DROP COLUMN IF EXISTS photo_side_url;
