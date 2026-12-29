-- The kitchen's and the stock room's view of orders: see what to cook or
-- pick and move an order through preparing, ready, picking and packed.
-- The server hides every amount from it, and it cannot accept, cancel,
-- refund, hand over or complete an order.
INSERT INTO vendor_permissions (id, code, description, category, is_high_risk) VALUES
    ('perm_vendor_orders_prepare', 'vendor.orders.prepare',
     'See orders to prepare or pick and mark them preparing, ready, picked or packed (no prices, cancelling or refunds).',
     'commerce', false)
ON CONFLICT (id) DO NOTHING;

INSERT INTO vendor_role_permissions (role_id, permission_id)
SELECT role_id, 'perm_vendor_orders_prepare'
  FROM (VALUES ('role_owner'), ('role_general_manager'), ('role_branch_manager'),
               ('role_kitchen_pastry'), ('role_shop_inventory')) AS roles(role_id)
ON CONFLICT DO NOTHING;
