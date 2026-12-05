-- X2 / spec 64.4: personal contact and precise location columns sealed at
-- rest.
--
-- The contact columns keep their names and text type and are sealed in place
-- by the application (envelope encryption, ADR-014): a column holds either a
-- sealed value or, until the backfill reaches the row, the legacy plaintext,
-- and readers accept both. A migration cannot reach the key management
-- service, so it only adds structure; the service's backfill worker and
-- cmd/fieldcrypto-backfill seal the existing rows.
--
-- Columns that features search by equality get a deterministic keyed blind
-- index (HMAC) next to them. The uniqueness rules that sat on the plaintext
-- move onto the index as well; the old plaintext indexes stay for rows the
-- backfill has not reached (sealed values are random and never collide).
ALTER TABLE fleet_partner_corporate_identities
    ADD COLUMN IF NOT EXISTS email_bidx text,
    ADD COLUMN IF NOT EXISTS phone_bidx text;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_partner_identity_email_bidx
    ON fleet_partner_corporate_identities (email_bidx) WHERE status <> 'ARCHIVED' AND email_bidx IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_partner_identity_phone_bidx
    ON fleet_partner_corporate_identities (phone_bidx) WHERE status <> 'ARCHIVED' AND phone_bidx IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_fleet_partner_identity_email_bidx_all
    ON fleet_partner_corporate_identities (email_bidx) WHERE email_bidx IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_fleet_partner_identity_phone_bidx_all
    ON fleet_partner_corporate_identities (phone_bidx) WHERE phone_bidx IS NOT NULL;

ALTER TABLE fleet_partner_organization_staff_invitations
    ADD COLUMN IF NOT EXISTS email_bidx text;
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_partner_staff_invitation_pending_bidx
    ON fleet_partner_organization_staff_invitations (organization_id, email_bidx)
    WHERE status = 'PENDING' AND email_bidx IS NOT NULL;

-- Live and historical precise location of a person (spec 64.5
-- Location/telemetry): the pair is sealed into one text column and the
-- numeric columns are left NULL for sealed rows.
ALTER TABLE fleet_partner_tracking_projections ADD COLUMN IF NOT EXISTS location_sealed text;
ALTER TABLE fleet_partner_proof_records ADD COLUMN IF NOT EXISTS location_sealed text;

-- Proof records stay append-only, with one exception: the sealing rewrite
-- (numeric coordinates moved into location_sealed, or a sealed pair resealed
-- under a new key; nothing else changed).
CREATE OR REPLACE FUNCTION fleet_partner_proof_records_guard() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'UPDATE'
       AND NEW.location_sealed IS NOT NULL AND NEW.latitude IS NULL AND NEW.longitude IS NULL
       AND (OLD.location_sealed IS NULL OR (OLD.latitude IS NULL AND OLD.longitude IS NULL))
       AND (to_jsonb(NEW) - ARRAY['latitude', 'longitude', 'location_sealed'])
           = (to_jsonb(OLD) - ARRAY['latitude', 'longitude', 'location_sealed']) THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'fleet_partner_proof_records is append-only' USING ERRCODE = 'check_violation';
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS trg_fleet_proof_records_append_only ON fleet_partner_proof_records;
CREATE TRIGGER trg_fleet_proof_records_append_only BEFORE UPDATE OR DELETE ON fleet_partner_proof_records
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_proof_records_guard();
