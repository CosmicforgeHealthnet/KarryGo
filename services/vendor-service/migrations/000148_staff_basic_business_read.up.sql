-- Every staff member may see the basics of the business they work for:
-- its name and status, its branches, its business types and its brands.
-- Without these the app cannot even show which business and branch a
-- kitchen, shop, finance or rider staff member is in. Nothing here is
-- sensitive: documents, bank details and settings stay with the roles
-- that already have them.
INSERT INTO vendor_role_permissions (role_id, permission_id)
SELECT r.id, p.id
FROM vendor_roles r
CROSS JOIN vendor_permissions p
WHERE r.id IN ('role_branch_manager', 'role_kitchen_pastry', 'role_shop_inventory',
               'role_procurement', 'role_crm_support', 'role_marketing',
               'role_finance', 'role_vendor_rider')
  AND p.code IN ('vendor.business.read', 'vendor.branches.read',
                 'vendor.capabilities.read', 'vendor.brands.read')
ON CONFLICT DO NOTHING;
