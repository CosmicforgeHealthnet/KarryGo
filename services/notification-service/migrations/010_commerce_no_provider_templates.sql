-- No rider accepted a vendor order in time, so the platform cancelled it.
-- Before preparation the refund is automatic; after it, support settles it.
INSERT INTO notification_templates(key, locale, title, body, default_channels, active)
VALUES
 ('commerce.customer.no_provider','en-NG','No rider available','We could not find a rider for your order, so it was cancelled and you have been refunded in full.','["push","websocket","in_app"]',true),
 ('commerce.vendor.no_provider','en-NG','Order cancelled','An order was cancelled because no rider was available. Do not prepare it.','["push","websocket","in_app"]',true),
 ('commerce.customer.provider_lost','en-NG','Order cancelled','Your rider cancelled and no replacement was found, so the order was cancelled. Our team will refund you shortly.','["push","websocket","in_app"]',true),
 ('commerce.vendor.provider_lost','en-NG','Order cancelled','The rider for a prepared order cancelled and no replacement was found. Our team will contact you about payment for this order.','["push","websocket","in_app"]',true)
ON CONFLICT (key, locale) DO UPDATE SET title=EXCLUDED.title,body=EXCLUDED.body,default_channels=EXCLUDED.default_channels,active=EXCLUDED.active,updated_at=now();
