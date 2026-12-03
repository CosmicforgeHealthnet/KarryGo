package http

import (
	"context"
	"strings"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/warehouse/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/cursor"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/pagination"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// ItemDefinitionUseCases is the item master slice of the warehouse use cases
// (W4, Section 59 /inventory-items).
type ItemDefinitionUseCases interface {
	CreateItemDefinition(ctx context.Context, t tenant.Context, v models.ItemDefinition) (models.ItemDefinition, error)
	GetItemDefinition(ctx context.Context, t tenant.Context, id string) (models.ItemDefinition, error)
	ListItemDefinitionsPage(ctx context.Context, t tenant.Context, f models.ItemDefinitionFilter) ([]models.ItemDefinition, *models.ItemDefinition, error)
}

// itemDefinitionRoutes are the item master routes.
func itemDefinitionRoutes() []Route {
	const inv = "WAREHOUSE_INVENTORY_ENABLED"
	return []Route{
		{"GET", "/inventory-items", "listInventoryItems", "warehouse_inventory.read", inv, "corporate", false, false},
		{"POST", "/inventory-items", "createInventoryItem", "warehouse_inventory.manage_items", inv, "corporate", true, false},
		{"GET", "/inventory-items/:itemDefinitionId", "getInventoryItem", "warehouse_inventory.read", inv, "corporate", false, false},
	}
}

// itemDefinitionPage is one item master page with its continuation cursor.
type itemDefinitionPage struct {
	data []models.ItemDefinition
	next string
}

// itemDefinitions runs an item master operation. handled is false for every
// other operation ID.
func (h *Handler) itemDefinitions(c *gin.Context, t tenant.Context, r Route) (out any, err error, handled bool) {
	switch r.OperationID {
	case "listInventoryItems", "createInventoryItem", "getInventoryItem":
	default:
		return nil, nil, false
	}
	s, ok := h.s.(ItemDefinitionUseCases)
	if !ok {
		return nil, apperrors.Unavailable("The item master is unavailable.", nil), true
	}
	switch r.OperationID {
	case "createInventoryItem":
		var b models.ItemDefinition
		if !bindWH(c, &b) {
			return nil, errBoundSentinel, true
		}
		out, err = s.CreateItemDefinition(c, t, b)
	case "getInventoryItem":
		out, err = s.GetItemDefinition(c, t, c.Param("itemDefinitionId"))
	case "listInventoryItems":
		p, e := pagination.Parse(c.Query("limit"), "")
		if e != nil {
			return nil, e, true
		}
		f := models.ItemDefinitionFilter{OwnerType: strings.TrimSpace(c.Query("ownerType")),
			OwnerReference: strings.TrimSpace(c.Query("ownerReference")), SKU: strings.TrimSpace(c.Query("sku")),
			ItemType: c.Query("itemType"), Status: c.Query("status"), Limit: p.Limit}
		position, hasCursor, e := cursor.Decode(c.Query("cursor"))
		if e != nil {
			return nil, apperrors.Validation("The cursor is not valid.", []apperrors.FieldViolation{{Field: "cursor", Message: "Malformed."}}), true
		}
		if hasCursor {
			after := position.SortTime()
			f.After, f.AfterID = &after, position.LastID
		}
		rows, last, e := s.ListItemDefinitionsPage(c, t, f)
		if e != nil {
			return nil, e, true
		}
		next := ""
		if last != nil {
			next = cursor.EncodeTime(last.CreatedAt, last.ID)
		}
		out = itemDefinitionPage{data: rows, next: next}
	}
	return out, err, true
}
