-- New shops use KarryGo; existing explicit delivery choices remain unchanged.
ALTER TABLE vendor_delivery_policies ALTER COLUMN delivery_mode SET DEFAULT 'PLATFORM';
