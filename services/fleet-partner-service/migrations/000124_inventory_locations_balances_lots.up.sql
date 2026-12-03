-- W3 / spec 57.5 and 57.6: inventory_locations, inventory_balances and
-- inventory_lots.
--
-- Parts stock was a single per-part projection with a free-text location on
-- each movement. Locations are now rows, and each (location, part) pair has
-- a balance maintained in the same transaction as the stock movement that
-- changes it. The per-part projection stays and always equals the sum of the
-- part's balances.
CREATE TABLE IF NOT EXISTS fleet_partner_inventory_locations (
    id              text PRIMARY KEY,
    organization_id text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    branch_id       text NOT NULL REFERENCES fleet_partner_branches (id) ON DELETE RESTRICT,
    code            text NOT NULL CHECK (length(code) BETWEEN 1 AND 120),
    name            text NOT NULL DEFAULT '',
    status          text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'ARCHIVED')),
    created_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (organization_id, branch_id, code)
);

CREATE TABLE IF NOT EXISTS fleet_partner_inventory_balances (
    organization_id       text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    inventory_location_id text NOT NULL REFERENCES fleet_partner_inventory_locations (id) ON DELETE RESTRICT,
    part_id               text NOT NULL REFERENCES fleet_partner_parts (id) ON DELETE RESTRICT,
    quantity_on_hand      numeric(18,3) NOT NULL DEFAULT 0 CHECK (quantity_on_hand >= 0),
    quantity_reserved     numeric(18,3) NOT NULL DEFAULT 0 CHECK (quantity_reserved >= 0),
    version               bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    updated_at            timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (inventory_location_id, part_id),
    CHECK (quantity_reserved <= quantity_on_hand)
);
CREATE INDEX IF NOT EXISTS idx_fleet_inventory_balances_part
    ON fleet_partner_inventory_balances (organization_id, part_id);

-- Movements recorded before this migration name their location by text.
INSERT INTO fleet_partner_inventory_locations (id, organization_id, branch_id, code, name)
SELECT DISTINCT ON (p.organization_id, p.branch_id, COALESCE(NULLIF(m.location_reference, ''), 'DEFAULT'))
       'ilc_' || md5(p.organization_id || ':' || p.branch_id || ':' || COALESCE(NULLIF(m.location_reference, ''), 'DEFAULT')),
       p.organization_id, p.branch_id, COALESCE(NULLIF(m.location_reference, ''), 'DEFAULT'),
       COALESCE(NULLIF(m.location_reference, ''), 'DEFAULT')
FROM fleet_partner_stock_movements m
JOIN fleet_partner_parts p ON p.organization_id = m.organization_id AND p.id = m.part_id
ON CONFLICT DO NOTHING;

INSERT INTO fleet_partner_inventory_balances (organization_id, inventory_location_id, part_id, quantity_on_hand)
SELECT p.organization_id, l.id, p.id,
       GREATEST(0, sum(CASE WHEN m.movement_type IN ('ISSUE', 'TRANSFER_OUT') THEN -m.quantity ELSE m.quantity END))
FROM fleet_partner_stock_movements m
JOIN fleet_partner_parts p ON p.organization_id = m.organization_id AND p.id = m.part_id
JOIN fleet_partner_inventory_locations l ON l.organization_id = p.organization_id AND l.branch_id = p.branch_id
     AND l.code = COALESCE(NULLIF(m.location_reference, ''), 'DEFAULT')
GROUP BY p.organization_id, l.id, p.id
ON CONFLICT DO NOTHING;

-- Spec 57.6: lots of warehouse stock lines, with their dates.
CREATE TABLE IF NOT EXISTS fleet_partner_inventory_lots (
    id                text PRIMARY KEY,
    organization_id   text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    inventory_item_id text NOT NULL REFERENCES fleet_partner_inventory_items (id) ON DELETE RESTRICT,
    lot_number        text NOT NULL CHECK (length(lot_number) BETWEEN 1 AND 120),
    manufacture_date  date,
    expiry_date       date,
    status            text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'QUARANTINED', 'EXPIRED')),
    created_at        timestamptz NOT NULL DEFAULT now(),
    UNIQUE (inventory_item_id, lot_number),
    CHECK (manufacture_date IS NULL OR expiry_date IS NULL OR expiry_date >= manufacture_date)
);
CREATE INDEX IF NOT EXISTS idx_fleet_inventory_lots_expiry
    ON fleet_partner_inventory_lots (organization_id, expiry_date) WHERE status = 'ACTIVE';

INSERT INTO fleet_partner_inventory_lots (id, organization_id, inventory_item_id, lot_number, expiry_date, status)
SELECT 'ilt_' || md5(i.id || ':' || i.lot_reference), i.organization_id, i.id, i.lot_reference, i.expiry_at::date,
       CASE WHEN i.status = 'QUARANTINED' THEN 'QUARANTINED' WHEN i.status = 'EXPIRED' THEN 'EXPIRED' ELSE 'ACTIVE' END
FROM fleet_partner_inventory_items i
WHERE i.lot_reference <> ''
ON CONFLICT DO NOTHING;
