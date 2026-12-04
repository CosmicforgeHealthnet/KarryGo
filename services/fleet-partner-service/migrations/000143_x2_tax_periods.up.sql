-- X2 / spec 64.5: tax periods.
--
-- Retention and invoicing needed to know whether a tax period is still open.
-- W5 approximated "open" as the current calendar month. This table is the
-- real record: one row per organization and calendar month (in the
-- organization's timezone, bounds stored as instants). A month with no row
-- is OPEN. Closing is explicit, audited and step-up protected; a closed
-- period is final (no reopen route) and nothing may be posted into it.
CREATE TABLE IF NOT EXISTS fleet_partner_tax_periods (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    period_key      text NOT NULL CHECK (period_key ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'),
    starts_at       timestamptz NOT NULL,
    ends_at         timestamptz NOT NULL,
    status          text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'CLOSED')),
    closed_at       timestamptz,
    closed_by       text NOT NULL DEFAULT '',
    close_reason    text NOT NULL DEFAULT '',
    step_up_reference text NOT NULL DEFAULT '',
    version         bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_at      timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (organization_id, period_key),
    CHECK (ends_at > starts_at),
    CHECK ((status = 'CLOSED') = (closed_at IS NOT NULL)),
    CHECK (status = 'OPEN' OR (closed_by <> '' AND close_reason <> ''))
);
CREATE INDEX IF NOT EXISTS idx_fleet_tax_periods_closed
    ON fleet_partner_tax_periods (organization_id, starts_at, ends_at) WHERE status = 'CLOSED';

-- A closed period never reopens and its bounds never move.
CREATE OR REPLACE FUNCTION fleet_partner_tax_period_guard() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status = 'CLOSED' THEN
            RAISE EXCEPTION 'a closed tax period cannot be deleted' USING ERRCODE = 'check_violation';
        END IF;
        RETURN OLD;
    END IF;
    IF OLD.status = 'CLOSED' THEN
        RAISE EXCEPTION 'a closed tax period cannot change' USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.starts_at <> OLD.starts_at OR NEW.ends_at <> OLD.ends_at OR NEW.period_key <> OLD.period_key THEN
        RAISE EXCEPTION 'tax period bounds cannot change' USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS trg_fleet_tax_periods_guard ON fleet_partner_tax_periods;
CREATE TRIGGER trg_fleet_tax_periods_guard BEFORE UPDATE OR DELETE ON fleet_partner_tax_periods
    FOR EACH ROW EXECUTE FUNCTION fleet_partner_tax_period_guard();

INSERT INTO fleet_partner_permissions (code, category, description, is_active) VALUES
    ('tax_periods.read', 'section22', 'Read the organization tax periods', true),
    ('tax_periods.close', 'section22', 'Close a tax period (final; nothing may be posted into it afterwards)', true)
ON CONFLICT (code) DO UPDATE SET category = excluded.category, description = excluded.description, is_active = true;
INSERT INTO fleet_partner_role_permissions (role_id, permission_code)
SELECT r.id, p.code FROM fleet_partner_roles r JOIN fleet_partner_permissions p ON p.code IN ('tax_periods.read', 'tax_periods.close')
WHERE r.id IN ('rol_system_owner', 'rol_system_finance') ON CONFLICT DO NOTHING;
