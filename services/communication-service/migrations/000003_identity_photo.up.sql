-- The photo or logo an account's own service gives for its chats.
ALTER TABLE comm_identities ADD COLUMN IF NOT EXISTS photo_url TEXT;
