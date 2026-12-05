-- Fleet staff chat and calls with the company's drivers, one chat per
-- assignment (communication-service). Owners, admins and operations staff
-- (dispatchers) get it; other roles only when an owner grants it.
INSERT INTO fleet_partner_permissions(code,category,description,is_active)
VALUES('driver_chat.use','driver_chat','Chat with and call the company''s drivers about their assignments',true)
ON CONFLICT(code) DO UPDATE SET category=EXCLUDED.category,description=EXCLUDED.description,is_active=true;
INSERT INTO fleet_partner_role_permissions(role_id,permission_code)
SELECT r.id,'driver_chat.use' FROM fleet_partner_roles r WHERE r.id IN('rol_system_owner','rol_system_admin','rol_system_operations')
ON CONFLICT DO NOTHING;
