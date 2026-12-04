package models

import (
	"errors"
	"strings"
	"time"
)

// Spec 57.5 (X1): parts reserved for a work order at one inventory
// location. Outstanding = reserved - issued - released; the location
// balance's quantity_reserved is the sum of the outstanding quantities.

// Part reservation statuses.
const (
	PartReservationReserved        = "RESERVED"
	PartReservationPartiallyIssued = "PARTIALLY_ISSUED"
	PartReservationIssued          = "ISSUED"
	PartReservationReleased        = "RELEASED"
)

// ErrInsufficientFreeStock means the free stock at the location (on hand
// minus already reserved) does not cover the request.
var ErrInsufficientFreeStock = errors.New("assets: free stock does not cover the reservation")

// PartReservation is one reservation of a part for a work order.
type PartReservation struct {
	ID                  string    `json:"id"`
	OrganizationID      string    `json:"organizationId"`
	WorkOrderID         string    `json:"workOrderId"`
	PartID              string    `json:"partId"`
	InventoryLocationID string    `json:"inventoryLocationId"`
	LocationCode        string    `json:"locationReference"`
	QuantityReserved    float64   `json:"quantityReserved"`
	QuantityIssued      float64   `json:"quantityIssued"`
	QuantityReleased    float64   `json:"quantityReleased"`
	QuantityOutstanding float64   `json:"quantityOutstanding"`
	Status              string    `json:"status"`
	CreatedBy           string    `json:"createdBy"`
	Version             int64     `json:"version"`
	CreatedAt           time.Time `json:"createdAt"`
	UpdatedAt           time.Time `json:"updatedAt"`
}

// Live reports whether the reservation still holds stock.
func (r PartReservation) Live() bool {
	return r.Status == PartReservationReserved || r.Status == PartReservationPartiallyIssued
}

// PartReservationStatus derives the status from the quantities (the same
// rule the table's CHECK enforces).
func PartReservationStatus(reserved, issued, released float64) string {
	switch {
	case issued+released < reserved && issued == 0:
		return PartReservationReserved
	case issued+released < reserved:
		return PartReservationPartiallyIssued
	case issued > 0:
		return PartReservationIssued
	}
	return PartReservationReleased
}

// ReservePartInput is POST /maintenance/work-orders/{id}/parts.
type ReservePartInput struct {
	PartID            string  `json:"partId"`
	Quantity          float64 `json:"quantity"`
	LocationReference string  `json:"locationReference"`
}

// PartReservationAction is the issue / release body. Quantity 0 on release
// means everything outstanding.
type PartReservationAction struct {
	ExpectedVersion int64   `json:"expectedVersion"`
	Quantity        float64 `json:"quantity"`
	Reason          string  `json:"reason"`
}

// InventoryLocationCode normalizes a location reference into the inventory
// location code (spec 57.5 inventory_locations): blank means DEFAULT.
func InventoryLocationCode(reference string) string {
	if code := strings.TrimSpace(reference); code != "" {
		return code
	}
	return "DEFAULT"
}
