package repositories

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/models"
)

const itemDefinitionCols = `id,organization_id,owner_type,owner_reference,sku,name,description,item_type,unit,lot_tracking,serial_tracking,expiry_tracking,handling_rules,status,version,created_by,created_at,updated_at`

func scanItemDefinition(row pgx.Row) (models.ItemDefinition, error) {
	var v models.ItemDefinition
	e := row.Scan(&v.ID, &v.OrganizationID, &v.OwnerType, &v.OwnerReference, &v.SKU, &v.Name, &v.Description, &v.ItemType,
		&v.Unit, &v.LotTracking, &v.SerialTracking, &v.ExpiryTracking, &v.HandlingRules, &v.Status, &v.Version,
		&v.CreatedBy, &v.CreatedAt, &v.UpdatedAt)
	return v, e
}

// InsertItemDefinition stores a new item master row. A duplicate
// (organization, owner, sku) returns the unique-violation error unchanged.
func (r *Repository) InsertItemDefinition(ctx context.Context, q database.Querier, v models.ItemDefinition) (models.ItemDefinition, error) {
	return scanItemDefinition(r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_inventory_item_definitions(id,organization_id,owner_type,owner_reference,sku,name,description,item_type,unit,lot_tracking,serial_tracking,expiry_tracking,handling_rules,status,created_by)
		VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15) RETURNING `+itemDefinitionCols,
		v.ID, v.OrganizationID, v.OwnerType, v.OwnerReference, v.SKU, v.Name, v.Description, v.ItemType, v.Unit,
		v.LotTracking, v.SerialTracking, v.ExpiryTracking, v.HandlingRules, v.Status, v.CreatedBy))
}

// GetItemDefinition reads one item master row.
func (r *Repository) GetItemDefinition(ctx context.Context, q database.Querier, org, id string) (models.ItemDefinition, error) {
	return scanItemDefinition(r.q(q).QueryRow(ctx, `SELECT `+itemDefinitionCols+` FROM fleet_partner_inventory_item_definitions WHERE organization_id=$1 AND id=$2`, org, id))
}

// ItemDefinitionByKey reads the master of (owner, sku); pgx.ErrNoRows when the
// SKU has no master.
func (r *Repository) ItemDefinitionByKey(ctx context.Context, q database.Querier, org, ownerType, ownerReference, sku string) (models.ItemDefinition, error) {
	return scanItemDefinition(r.q(q).QueryRow(ctx, `SELECT `+itemDefinitionCols+` FROM fleet_partner_inventory_item_definitions WHERE organization_id=$1 AND owner_type=$2 AND owner_reference=$3 AND sku=$4`, org, ownerType, ownerReference, sku))
}

// ListItemDefinitions returns up to limit rows newest first, keyset on
// (created_at, id) after the given position.
func (r *Repository) ListItemDefinitions(ctx context.Context, org string, f models.ItemDefinitionFilter) ([]models.ItemDefinition, error) {
	rows, e := r.db.Query(ctx, `SELECT `+itemDefinitionCols+` FROM fleet_partner_inventory_item_definitions
		WHERE organization_id=$1 AND($2=''OR owner_type=$2)AND($3=''OR owner_reference=$3)AND($4=''OR sku=$4)
		  AND($5=''OR item_type=$5)AND($6=''OR status=$6)
		  AND($8::timestamptz IS NULL OR(created_at,id)<($8::timestamptz,$9))
		ORDER BY created_at DESC,id DESC LIMIT $7`,
		org, f.OwnerType, f.OwnerReference, f.SKU, f.ItemType, f.Status, f.Limit, f.After, f.AfterID)
	if e != nil {
		return nil, e
	}
	return collect(rows, scanItemDefinition)
}

// SetItemDefinitionOnStock links a stock line to its master. A line that is
// already linked keeps its link.
func (r *Repository) SetItemDefinitionOnStock(ctx context.Context, q database.Querier, org, itemID, definitionID string) error {
	_, e := r.q(q).Exec(ctx, `UPDATE fleet_partner_inventory_items SET item_definition_id=$3 WHERE organization_id=$1 AND id=$2 AND item_definition_id IS NULL`, org, itemID, definitionID)
	return e
}

// SetReceiptLineItemDefinition records the master and expiry of an expected
// receipt line.
func (r *Repository) SetReceiptLineItemDefinition(ctx context.Context, q database.Querier, org, lineID, definitionID string, expiry *time.Time) error {
	_, e := r.q(q).Exec(ctx, `UPDATE fleet_partner_warehouse_receipt_lines SET item_definition_id=NULLIF($3,''),expiry_at=$4 WHERE organization_id=$1 AND id=$2`, org, lineID, definitionID, expiry)
	return e
}
