DELETE FROM fleet_partner_role_permissions WHERE permission_code IN ('tax_periods.read', 'tax_periods.close');
DELETE FROM fleet_partner_permissions WHERE code IN ('tax_periods.read', 'tax_periods.close');
DROP TABLE IF EXISTS fleet_partner_tax_periods;
DROP FUNCTION IF EXISTS fleet_partner_tax_period_guard();
