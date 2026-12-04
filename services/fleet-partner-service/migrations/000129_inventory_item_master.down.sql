DELETE FROM fleet_partner_role_permissions WHERE permission_code='warehouse_inventory.manage_items';
DELETE FROM fleet_partner_permissions WHERE code='warehouse_inventory.manage_items';
ALTER TABLE fleet_partner_warehouse_receipt_lines DROP COLUMN IF EXISTS expiry_at, DROP COLUMN IF EXISTS item_definition_id;
DROP INDEX IF EXISTS idx_fleet_inventory_items_definition;
ALTER TABLE fleet_partner_inventory_items DROP COLUMN IF EXISTS item_definition_id;
DROP TABLE IF EXISTS fleet_partner_inventory_item_definitions;
