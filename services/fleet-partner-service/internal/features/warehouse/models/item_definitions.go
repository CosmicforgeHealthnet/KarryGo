package models

import (
	"encoding/json"
	"time"
)

// ItemDefinition is the inventory item master (W4, Section 59
// /inventory-items): what a customer (owner) stores under one SKU and how it
// must be tracked. Stock itself stays in Item, which references its master.
type ItemDefinition struct {
	ID             string          `json:"id"`
	OrganizationID string          `json:"organizationId"`
	OwnerType      string          `json:"ownerType"`
	OwnerReference string          `json:"ownerReference"`
	SKU            string          `json:"sku"`
	Name           string          `json:"name"`
	Description    string          `json:"description"`
	ItemType       string          `json:"itemType"`
	Unit           string          `json:"unit"`
	LotTracking    bool            `json:"lotTracking"`
	SerialTracking bool            `json:"serialTracking"`
	ExpiryTracking bool            `json:"expiryTracking"`
	HandlingRules  json.RawMessage `json:"handlingRules"`
	Status         string          `json:"status"`
	Version        int64           `json:"version"`
	CreatedBy      string          `json:"createdBy"`
	CreatedAt      time.Time       `json:"createdAt"`
	UpdatedAt      time.Time       `json:"updatedAt"`
}

// ItemDefinitionFilter selects one keyset page of the item master.
type ItemDefinitionFilter struct {
	OwnerType, OwnerReference, SKU, ItemType, Status string
	Limit                                            int
	After                                            *time.Time
	AfterID                                          string
}

// ItemTypes are the accepted item master types.
var ItemTypes = map[string]bool{"STANDARD": true, "PERISHABLE": true, "HAZARDOUS": true, "FRAGILE": true,
	"HIGH_VALUE": true, "BULK": true, "TEMPERATURE_CONTROLLED": true, "OTHER": true}

// ItemDefinitionStatuses are the item master statuses.
var ItemDefinitionStatuses = map[string]bool{"ACTIVE": true, "INACTIVE": true, "ARCHIVED": true}

// TrackingViolation reports the first tracking rule a received quantity
// breaks, or "" when the receipt satisfies the master. A serial-tracked item
// is received one unit per serial number.
func (d ItemDefinition) TrackingViolation(unit, lot, serial string, expiry *time.Time, quantity float64) (field, message string) {
	switch {
	case unit != "" && unit != d.Unit:
		return "unit", "Must be " + d.Unit + ", the unit of the item master."
	case d.LotTracking && lot == "":
		return "lotReference", "Required: this item is lot tracked."
	case d.SerialTracking && serial == "":
		return "serialReference", "Required: this item is serial tracked."
	case d.SerialTracking && quantity > 1:
		return "quantity", "A serial-tracked item is received one unit per serial number."
	case d.ExpiryTracking && expiry == nil:
		return "expiryAt", "Required: this item is expiry tracked."
	}
	return "", ""
}
