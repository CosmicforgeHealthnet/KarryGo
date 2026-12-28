DELETE FROM vendor_role_permissions rp
USING vendor_permissions p
WHERE rp.permission_id = p.id
  AND rp.role_id IN ('role_branch_manager', 'role_kitchen_pastry', 'role_shop_inventory',
                     'role_procurement', 'role_crm_support', 'role_marketing',
                     'role_finance', 'role_vendor_rider')
  AND p.code IN ('vendor.business.read', 'vendor.branches.read',
                 'vendor.capabilities.read', 'vendor.brands.read');
