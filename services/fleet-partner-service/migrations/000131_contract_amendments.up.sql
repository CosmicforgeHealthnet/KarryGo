-- W4 (Section 59): POST /contracts/{id}/amendments.
-- An amendment proposes a new immutable version of an ACTIVE contract with
-- its own effective dates. It goes through the same approval policy as a
-- contract activation and, once activated, becomes the next row of
-- fleet_partner_contract_versions; the version it was drafted against and
-- every earlier version stay untouched. The proposed content of an amendment
-- is frozen from the moment it is created.
CREATE TABLE IF NOT EXISTS fleet_partner_contract_amendments (
    id                      text PRIMARY KEY,
    organization_id         text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    contract_id             text NOT NULL REFERENCES fleet_partner_contracts (id) ON DELETE RESTRICT,
    base_version_id         text NOT NULL REFERENCES fleet_partner_contract_versions (id) ON DELETE RESTRICT,
    proposed_version_number integer NOT NULL CHECK (proposed_version_number >= 2),
    effective_from          timestamptz NOT NULL,
    effective_to            timestamptz,
    service_scope           jsonb NOT NULL DEFAULT '{}'::jsonb,
    commercial_snapshot     jsonb NOT NULL DEFAULT '{}'::jsonb,
    renewal_terms           jsonb NOT NULL DEFAULT '{}'::jsonb,
    termination_terms       jsonb NOT NULL DEFAULT '{}'::jsonb,
    reason                  text NOT NULL CHECK (reason <> ''),
    content_fingerprint     text NOT NULL,
    status                  text NOT NULL
                            CHECK (status IN ('AWAITING_APPROVAL', 'APPROVED', 'ACTIVATED', 'SUPERSEDED')),
    approval_request_id     text,
    contract_version_id     text REFERENCES fleet_partner_contract_versions (id) ON DELETE RESTRICT,
    idempotency_key         text NOT NULL,
    created_by              text NOT NULL,
    activated_by            text NOT NULL DEFAULT '',
    activated_at            timestamptz,
    version                 bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now(),
    CHECK (effective_to IS NULL OR effective_to > effective_from),
    UNIQUE (organization_id, idempotency_key)
);

-- One open amendment per contract.
CREATE UNIQUE INDEX IF NOT EXISTS uq_fleet_contract_amendments_open
    ON fleet_partner_contract_amendments (contract_id)
    WHERE status IN ('AWAITING_APPROVAL', 'APPROVED');
CREATE INDEX IF NOT EXISTS idx_fleet_contract_amendments_contract
    ON fleet_partner_contract_amendments (organization_id, contract_id, created_at DESC);

-- The proposed agreement is immutable; only the lifecycle columns move, and
-- only forward.
CREATE OR REPLACE FUNCTION fleet_partner_contract_amendment_guard() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'contract amendments are append-only' USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.contract_id IS DISTINCT FROM OLD.contract_id
       OR NEW.base_version_id IS DISTINCT FROM OLD.base_version_id
       OR NEW.proposed_version_number IS DISTINCT FROM OLD.proposed_version_number
       OR NEW.effective_from IS DISTINCT FROM OLD.effective_from
       OR NEW.effective_to IS DISTINCT FROM OLD.effective_to
       OR NEW.service_scope IS DISTINCT FROM OLD.service_scope
       OR NEW.commercial_snapshot IS DISTINCT FROM OLD.commercial_snapshot
       OR NEW.renewal_terms IS DISTINCT FROM OLD.renewal_terms
       OR NEW.termination_terms IS DISTINCT FROM OLD.termination_terms
       OR NEW.reason IS DISTINCT FROM OLD.reason
       OR NEW.content_fingerprint IS DISTINCT FROM OLD.content_fingerprint
       OR NEW.approval_request_id IS DISTINCT FROM OLD.approval_request_id
       OR NEW.created_by IS DISTINCT FROM OLD.created_by THEN
        RAISE EXCEPTION 'the content of a contract amendment is immutable' USING ERRCODE = 'check_violation';
    END IF;
    IF OLD.status IN ('ACTIVATED', 'SUPERSEDED') THEN
        RAISE EXCEPTION 'a closed contract amendment cannot change' USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_fleet_contract_amendments_guard
    BEFORE UPDATE OR DELETE ON fleet_partner_contract_amendments
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_contract_amendment_guard();
