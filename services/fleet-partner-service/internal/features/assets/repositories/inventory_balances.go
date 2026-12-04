package repositories

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// InventoryLocationCode normalizes a movement's location reference into the
// inventory location code (spec 57.5 inventory_locations).
func InventoryLocationCode(reference string) string {
	if code := strings.TrimSpace(reference); code != "" {
		return code
	}
	return "DEFAULT"
}

// ApplyLocationBalance applies delta to the (location, part) balance inside
// the caller's transaction, creating the location and the balance on first
// use, and returns the new on-hand quantity.
func (r *Repository) ApplyLocationBalance(ctx context.Context, q database.Querier, org, branchID, partID, locationReference string, delta float64) (float64, error) {
	code := InventoryLocationCode(locationReference)
	var locationID string
	if err := r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_inventory_locations(id,organization_id,branch_id,code,name)
		VALUES($1,$2,$3,$4,$4) ON CONFLICT(organization_id,branch_id,code) DO UPDATE SET code=EXCLUDED.code RETURNING id`,
		ids.New("ilc"), org, branchID, code).Scan(&locationID); err != nil {
		return 0, err
	}
	// UPDATE first: a CHECK is evaluated on an INSERT's proposed row before
	// ON CONFLICT is considered, so a decrement cannot go through an upsert.
	var onHand float64
	err := r.q(q).QueryRow(ctx, `UPDATE fleet_partner_inventory_balances SET quantity_on_hand=quantity_on_hand+$3,
		version=version+1, updated_at=now() WHERE inventory_location_id=$1 AND part_id=$2 RETURNING quantity_on_hand`,
		locationID, partID, delta).Scan(&onHand)
	if errors.Is(err, pgx.ErrNoRows) {
		if delta < 0 {
			return 0, models.ErrNegativeBalance
		}
		err = r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_inventory_balances(organization_id,inventory_location_id,part_id,quantity_on_hand)
			VALUES($1,$2,$3,$4) ON CONFLICT(inventory_location_id,part_id) DO UPDATE
			SET quantity_on_hand=fleet_partner_inventory_balances.quantity_on_hand+EXCLUDED.quantity_on_hand,
			    version=fleet_partner_inventory_balances.version+1, updated_at=now()
			RETURNING quantity_on_hand`, org, locationID, partID, delta).Scan(&onHand)
	}
	var pg *pgconn.PgError
	if errors.As(err, &pg) && pg.Code == "23514" {
		return 0, models.ErrNegativeBalance
	}
	return onHand, err
}
