-- W4 (Section 59): POST /inventory-items and GET /inventory-items.
-- The item master describes WHAT is stored for a customer (owner) and how it
-- must be tracked. fleet_partner_inventory_items is the stock line (what is
-- held, where, how much) and is extended with a reference to its master
-- rather than duplicated: one master row per (organization, owner, sku), many
-- stock lines per master.
CREATE TABLE IF NOT EXISTS fleet_partner_inventory_item_definitions (
    id               text PRIMARY KEY,
    organization_id  text NOT NULL REFERENCES fleet_partner_organizations (id) ON DELETE RESTRICT,
    owner_type       text NOT NULL CHECK (owner_type <> ''),
    owner_reference  text NOT NULL CHECK (owner_reference <> ''),
    sku              text NOT NULL CHECK (sku <> ''),
    name             text NOT NULL CHECK (name <> ''),
    description      text NOT NULL DEFAULT '',
    item_type        text NOT NULL DEFAULT 'STANDARD'
                     CHECK (item_type IN ('STANDARD', 'PERISHABLE', 'HAZARDOUS', 'FRAGILE', 'HIGH_VALUE',
                                          'BULK', 'TEMPERATURE_CONTROLLED', 'OTHER')),
    unit             text NOT NULL CHECK (unit <> ''),
    lot_tracking     boolean NOT NULL DEFAULT false,
    serial_tracking  boolean NOT NULL DEFAULT false,
    expiry_tracking  boolean NOT NULL DEFAULT false,
    handling_rules   jsonb NOT NULL DEFAULT '{}'::jsonb,
    status           text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'INACTIVE', 'ARCHIVED')),
    version          bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    created_by       text NOT NULL,
    created_at       timestamptz NOT NULL DEFAULT now(),
    updated_at       timestamptz NOT NULL DEFAULT now(),
    UNIQUE (organization_id, owner_type, owner_reference, sku)
);

CREATE INDEX IF NOT EXISTS idx_fleet_inventory_item_definitions_cursor
    ON fleet_partner_inventory_item_definitions (organization_id, created_at DESC, id DESC);

ALTER TABLE fleet_partner_inventory_items
    ADD COLUMN IF NOT EXISTS item_definition_id text
        REFERENCES fleet_partner_inventory_item_definitions (id) ON DELETE RESTRICT;
CREATE INDEX IF NOT EXISTS idx_fleet_inventory_items_definition
    ON fleet_partner_inventory_items (organization_id, item_definition_id)
    WHERE item_definition_id IS NOT NULL;

ALTER TABLE fleet_partner_warehouse_receipt_lines
    ADD COLUMN IF NOT EXISTS item_definition_id text
        REFERENCES fleet_partner_inventory_item_definitions (id) ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS expiry_at timestamptz;

INSERT INTO fleet_partner_permissions(code,category,description,is_active) VALUES
('warehouse_inventory.manage_items','warehouse_inventory','Manage the inventory item master',true)
ON CONFLICT(code) DO UPDATE SET category=excluded.category,description=excluded.description,is_active=true;
INSERT INTO fleet_partner_role_permissions(role_id,permission_code)
SELECT r.id,p.code FROM fleet_partner_roles r JOIN fleet_partner_permissions p ON p.code='warehouse_inventory.manage_items'
WHERE r.id IN('rol_system_owner','rol_system_operations') ON CONFLICT DO NOTHING;
