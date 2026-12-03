package usecases

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// ItemDefinitionRepository is the item master persistence (W4).
type ItemDefinitionRepository interface {
	InsertItemDefinition(ctx context.Context, q database.Querier, v models.ItemDefinition) (models.ItemDefinition, error)
	GetItemDefinition(ctx context.Context, q database.Querier, org, id string) (models.ItemDefinition, error)
	ItemDefinitionByKey(ctx context.Context, q database.Querier, org, ownerType, ownerReference, sku string) (models.ItemDefinition, error)
	ListItemDefinitions(ctx context.Context, org string, f models.ItemDefinitionFilter) ([]models.ItemDefinition, error)
	SetItemDefinitionOnStock(ctx context.Context, q database.Querier, org, itemID, definitionID string) error
	SetReceiptLineItemDefinition(ctx context.Context, q database.Querier, org, lineID, definitionID string, expiry *time.Time) error
}

func (s *Service) itemDefs() ItemDefinitionRepository {
	if r, ok := s.repo.(ItemDefinitionRepository); ok {
		return r
	}
	return nil
}

// Item master page bounds.
const (
	DefaultItemDefinitionPage = 50
	MaxItemDefinitionPage     = 200
)

// CreateItemDefinition adds an SKU to the item master of one owner (W4,
// Section 59 POST /inventory-items). The SKU is unique per organization and
// owner; a second definition of the same SKU is a conflict, not an update.
func (s *Service) CreateItemDefinition(ctx context.Context, t tenant.Context, v models.ItemDefinition) (models.ItemDefinition, error) {
	if e := s.gate(s.o.Flags.Inventory, true); e != nil {
		return v, e
	}
	repo := s.itemDefs()
	if repo == nil {
		return v, apperrors.Unavailable("The item master is unavailable.", nil)
	}
	v.OwnerType = strings.TrimSpace(v.OwnerType)
	v.OwnerReference = strings.TrimSpace(v.OwnerReference)
	v.SKU = strings.TrimSpace(v.SKU)
	v.Name = strings.TrimSpace(v.Name)
	v.Unit = strings.TrimSpace(v.Unit)
	v.ItemType = strings.ToUpper(strings.TrimSpace(v.ItemType))
	if v.ItemType == "" {
		v.ItemType = "STANDARD"
	}
	v.Status = strings.ToUpper(strings.TrimSpace(v.Status))
	if v.Status == "" {
		v.Status = "ACTIVE"
	}
	if len(v.HandlingRules) == 0 || string(v.HandlingRules) == "null" {
		v.HandlingRules = json.RawMessage(`{}`)
	}
	var violations []apperrors.FieldViolation
	for field, value := range map[string]string{"ownerType": v.OwnerType, "ownerReference": v.OwnerReference, "sku": v.SKU, "name": v.Name, "unit": v.Unit} {
		if value == "" {
			violations = append(violations, apperrors.FieldViolation{Field: field, Message: "Required."})
		}
	}
	if !models.ItemTypes[v.ItemType] {
		violations = append(violations, apperrors.FieldViolation{Field: "itemType", Message: "Not a supported item type."})
	}
	if !models.ItemDefinitionStatuses[v.Status] {
		violations = append(violations, apperrors.FieldViolation{Field: "status", Message: "Must be ACTIVE, INACTIVE or ARCHIVED."})
	}
	var rules map[string]any
	if json.Unmarshal(v.HandlingRules, &rules) != nil {
		violations = append(violations, apperrors.FieldViolation{Field: "handlingRules", Message: "Must be a JSON object."})
	}
	if len(violations) > 0 {
		return v, apperrors.Validation("Check the item details.", violations)
	}
	v.ID, v.OrganizationID, v.CreatedBy = ids.New("iid"), t.OrganizationID, t.ActorID
	e := s.tx(ctx, func(tx pgx.Tx) error {
		created, x := repo.InsertItemDefinition(ctx, tx, v)
		var pgErr *pgconn.PgError
		if errors.As(x, &pgErr) && pgErr.Code == "23505" {
			return apperrors.Conflict("This SKU already has an item master for this owner.", nil)
		}
		if x != nil {
			return x
		}
		v = created
		return s.record(ctx, tx, t, "inventory_item.created.v1", "inventory_item_definition", v.ID, v.Version,
			map[string]any{"itemDefinitionId": v.ID, "ownerType": v.OwnerType, "ownerReference": v.OwnerReference,
				"sku": v.SKU, "itemType": v.ItemType, "lotTracking": v.LotTracking, "serialTracking": v.SerialTracking,
				"expiryTracking": v.ExpiryTracking, "status": v.Status})
	})
	return v, e
}

// GetItemDefinition reads one item master row.
func (s *Service) GetItemDefinition(ctx context.Context, t tenant.Context, id string) (models.ItemDefinition, error) {
	if e := s.gate(s.o.Flags.Inventory, false); e != nil {
		return models.ItemDefinition{}, e
	}
	repo := s.itemDefs()
	if repo == nil {
		return models.ItemDefinition{}, apperrors.Unavailable("The item master is unavailable.", nil)
	}
	v, e := repo.GetItemDefinition(ctx, nil, t.OrganizationID, id)
	if errors.Is(e, pgx.ErrNoRows) {
		e = apperrors.NotFound("Inventory item not found.", nil)
	}
	return v, e
}

// ListItemDefinitionsPage returns one keyset page of the item master, newest
// first, and the last row when more rows exist.
func (s *Service) ListItemDefinitionsPage(ctx context.Context, t tenant.Context, f models.ItemDefinitionFilter) ([]models.ItemDefinition, *models.ItemDefinition, error) {
	if e := s.gate(s.o.Flags.Inventory, false); e != nil {
		return nil, nil, e
	}
	repo := s.itemDefs()
	if repo == nil {
		return nil, nil, apperrors.Unavailable("The item master is unavailable.", nil)
	}
	size := f.Limit
	if size <= 0 {
		size = DefaultItemDefinitionPage
	}
	if size > MaxItemDefinitionPage {
		size = MaxItemDefinitionPage
	}
	f.ItemType, f.Status = strings.ToUpper(f.ItemType), strings.ToUpper(f.Status)
	f.Limit = size + 1
	rows, e := repo.ListItemDefinitions(ctx, t.OrganizationID, f)
	if e != nil {
		return nil, nil, e
	}
	var last *models.ItemDefinition
	if len(rows) > size {
		rows = rows[:size]
		last = &rows[size-1]
	}
	return rows, last, nil
}

// receivableDefinition checks a receipt against the item master of its SKU.
// It returns "" when the SKU has no master (receiving stays as it was), and
// refuses an inactive master or a receipt that breaks a tracking rule.
func (s *Service) receivableDefinition(ctx context.Context, q database.Querier, org, ownerType, ownerReference, sku, unit, lot, serial string, expiry *time.Time, quantity float64) (string, error) {
	repo := s.itemDefs()
	if repo == nil {
		return "", nil
	}
	d, e := repo.ItemDefinitionByKey(ctx, q, org, strings.TrimSpace(ownerType), strings.TrimSpace(ownerReference), strings.TrimSpace(sku))
	if errors.Is(e, pgx.ErrNoRows) {
		return "", nil
	}
	if e != nil {
		return "", e
	}
	if d.Status != "ACTIVE" {
		return "", apperrors.Conflict("The item master for this SKU is not active, so it cannot be received.", nil)
	}
	if field, message := d.TrackingViolation(strings.TrimSpace(unit), strings.TrimSpace(lot), strings.TrimSpace(serial), expiry, quantity); field != "" {
		return "", apperrors.Validation("The receipt does not meet the item's tracking rules.", []apperrors.FieldViolation{{Field: field, Message: message}})
	}
	return d.ID, nil
}

// linkStockToDefinition records the master on a received stock line.
func (s *Service) linkStockToDefinition(ctx context.Context, tx pgx.Tx, org string, item *models.Item, definitionID string) error {
	if definitionID == "" || item.ItemDefinitionID != "" {
		return nil
	}
	if e := s.itemDefs().SetItemDefinitionOnStock(ctx, tx, org, item.ID, definitionID); e != nil {
		return e
	}
	item.ItemDefinitionID = definitionID
	return nil
}
