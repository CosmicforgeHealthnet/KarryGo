-- Rolling back returns every outstanding reservation to free stock (the
-- balance's quantity_reserved goes back to 0, as before 000144) and drops
-- the table. Issued quantities stay consumed: their ISSUE stock movements
-- are permanent.
UPDATE fleet_partner_inventory_balances SET quantity_reserved = 0, version = version + 1, updated_at = now()
    WHERE quantity_reserved <> 0;
DROP TABLE IF EXISTS fleet_partner_work_order_part_reservations;
