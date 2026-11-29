-- A commerce mission searches for a provider for a bounded window: the first
-- search from creation, and a replacement search from the moment the previous
-- provider was lost. ever_assigned tells the two apart.
ALTER TABLE commerce_missions
    ADD COLUMN search_deadline_at TIMESTAMPTZ NULL,
    ADD COLUMN ever_assigned BOOLEAN NOT NULL DEFAULT false;

UPDATE commerce_missions SET ever_assigned = true WHERE current_provider_id IS NOT NULL;
