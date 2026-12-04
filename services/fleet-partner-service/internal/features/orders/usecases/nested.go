package usecases

import (
	"context"
	"fmt"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// NestedCargoItemInput is one cargo item of a shipment created with its order.
type NestedCargoItemInput struct {
	Description              string `json:"description"`
	Quantity                 string `json:"quantity"`
	Unit                     string `json:"unit"`
	HandlingCategory         string `json:"handlingCategory"`
	HazardousClassification  string `json:"hazardousClassification"`
	DeclaredValueAmountMinor int64  `json:"declaredValueAmountMinor"`
	DeclaredValueCurrency    string `json:"declaredValueCurrency"`
}

// NestedPackageInput is one package of a shipment created with its order.
type NestedPackageInput struct {
	PackageType              string `json:"packageType"`
	Length                   string `json:"length"`
	Width                    string `json:"width"`
	Height                   string `json:"height"`
	DimensionUnit            string `json:"dimensionUnit"`
	Weight                   string `json:"weight"`
	WeightUnit               string `json:"weightUnit"`
	DeclaredValueAmountMinor int64  `json:"declaredValueAmountMinor"`
	DeclaredValueCurrency    string `json:"declaredValueCurrency"`
	HandlingInstructions     string `json:"handlingInstructions"`
}

// NestedShipmentInput is one shipment created with its order. Its stops are
// named by their index in the order's Stops.
type NestedShipmentInput struct {
	OriginStopIndex           int                    `json:"originStopIndex"`
	DestinationStopIndex      int                    `json:"destinationStopIndex"`
	CargoProfile              models.JSONMap         `json:"cargoProfile"`
	RequiredVehicleClass      string                 `json:"requiredVehicleClass"`
	RequiredServiceCapability string                 `json:"requiredServiceCapability"`
	DeclaredValueAmountMinor  int64                  `json:"declaredValueAmountMinor"`
	DeclaredValueCurrency     string                 `json:"declaredValueCurrency"`
	CargoItems                []NestedCargoItemInput `json:"cargoItems"`
	Packages                  []NestedPackageInput   `json:"packages"`
}

// NestedShipmentsPort creates the shipments, cargo items and packages of an
// order created in one command (Section 66 ORD-001). ValidateNested writes
// nothing; CreateNestedTx writes inside the order's own transaction, so the
// order, its stops, shipments, cargo, packages and their history commit
// together or not at all.
type NestedShipmentsPort interface {
	ValidateNested(shipments []NestedShipmentInput) []apperrors.FieldViolation
	CreateNestedTx(ctx context.Context, tx pgx.Tx, t tenant.Context, order models.Order, stops []models.OrderStop, shipments []NestedShipmentInput) error
}

// WithNestedShipments binds the nested shipment creation port.
func (s *Service) WithNestedShipments(port NestedShipmentsPort) *Service {
	s.nested = port
	return s
}

// validateNested checks the nested stops and shipments of a new order and
// returns every violation at once (Section 66 ORD-002). A shipment's origin
// must come before its destination in the stop sequence: a delivery planned
// ahead of its own pickup is a bad sequence, not something to fix later.
func (s *Service) validateNested(in CreateInput) []apperrors.FieldViolation {
	out := []apperrors.FieldViolation{}
	add := func(field, message string) {
		out = append(out, apperrors.FieldViolation{Field: field, Message: message})
	}
	for i, stop := range in.Stops {
		p := fmt.Sprintf("stops[%d]", i)
		if !models.ValidStopType(stop.StopType) {
			add(p+".stopType", "unsupported")
		}
		if !validTimezone(stop.Timezone) {
			add(p+".timezone", "invalid")
		}
		if models.ValidateCoordinates(stop.Latitude, stop.Longitude) != nil {
			add(p+".latitude", "invalid")
		}
		if stop.TimeWindowStart != nil && stop.TimeWindowEnd != nil && stop.TimeWindowEnd.Before(*stop.TimeWindowStart) {
			add(p+".timeWindowEnd", "before_start")
		}
	}
	if len(in.Shipments) == 0 {
		return out
	}
	if s.nested == nil {
		add("shipments", "unsupported")
		return out
	}
	for i, sh := range in.Shipments {
		p := fmt.Sprintf("shipments[%d]", i)
		inRange := func(idx int) bool { return idx >= 0 && idx < len(in.Stops) }
		if !inRange(sh.OriginStopIndex) {
			add(p+".originStopIndex", "out_of_range")
		}
		if !inRange(sh.DestinationStopIndex) {
			add(p+".destinationStopIndex", "out_of_range")
		}
		if inRange(sh.OriginStopIndex) && inRange(sh.DestinationStopIndex) && sh.OriginStopIndex >= sh.DestinationStopIndex {
			add(p+".destinationStopIndex", "sequence_invalid")
		}
		if inRange(sh.OriginStopIndex) && inRange(sh.DestinationStopIndex) && sh.OriginStopIndex < sh.DestinationStopIndex {
			origin, destination := in.Stops[sh.OriginStopIndex], in.Stops[sh.DestinationStopIndex]
			if origin.TimeWindowStart != nil && destination.TimeWindowEnd != nil && destination.TimeWindowEnd.Before(*origin.TimeWindowStart) {
				add(p+".destinationStopIndex", "time_window_before_origin")
			}
		}
	}
	return append(out, s.nested.ValidateNested(in.Shipments)...)
}

// createNestedTx writes the nested stops and shipments of a new order inside
// its transaction.
func (s *Service) createNestedTx(ctx context.Context, tx pgx.Tx, t tenant.Context, order models.Order, in CreateInput) error {
	stops := make([]models.OrderStop, 0, len(in.Stops))
	for i, stop := range in.Stops {
		created, err := s.opts.Repository.CreateStop(ctx, tx, models.OrderStop{
			ID: ids.New(repositories.PrefixStop), OrganizationID: t.OrganizationID, OrderID: order.ID, Sequence: i,
			StopType: stop.StopType, CustomerLocationID: stop.CustomerLocationID, AddressSnapshot: stop.AddressSnapshot.Clone(),
			Latitude: stop.Latitude, Longitude: stop.Longitude, TimeWindowStart: stop.TimeWindowStart, TimeWindowEnd: stop.TimeWindowEnd,
			Timezone: stop.Timezone, ContactSnapshot: stop.ContactSnapshot.Clone(), Instructions: strings.TrimSpace(stop.Instructions),
			Status: models.StopStatusPending,
		})
		if err != nil {
			return err
		}
		if err = s.opts.Audit.Record(ctx, tx, audit.EntryFromTenant(t, "orders.stop.added", "order_stop", created.ID)); err != nil {
			return err
		}
		stops = append(stops, created)
	}
	if err := s.opts.Repository.AppendHistory(ctx, tx, models.OrderHistory{OrganizationID: t.OrganizationID, OrderID: order.ID,
		PreviousStatus: "", NewStatus: models.StatusDraft, ReasonCode: "CREATED", ActorType: string(t.ActorType),
		ActorID: t.ActorID, CorrelationID: t.CorrelationID}); err != nil {
		return err
	}
	if len(in.Shipments) == 0 {
		return nil
	}
	return s.nested.CreateNestedTx(ctx, tx, t, order, stops, in.Shipments)
}
