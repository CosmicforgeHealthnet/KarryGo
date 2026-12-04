package usecases

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// ValidateForNewOrder validates a shipment and its cargo items supplied with
// a new order (Section 66 ORD-001/ORD-002) without writing anything. Every
// violation is returned at once, with field names under prefix (for example
// "shipments[0].cargoItems[1].hazardousClassification").
//
// Restricted cargo must be declared: a cargo item whose handling category is
// DANGEROUS_GOODS or RESTRICTED must name its hazardous classification, so a
// restricted item can never enter an order described only by free text.
func ValidateForNewOrder(prefix string, in CreateInput, cargo []AddCargoItemInput) []apperrors.FieldViolation {
	out := []apperrors.FieldViolation{}
	add := func(field, message string) {
		out = append(out, apperrors.FieldViolation{Field: prefix + "." + field, Message: message})
	}
	if in.DeclaredValueAmountMinor < 0 {
		add("declaredValueAmountMinor", "negative")
	}
	if !models.ValidateCurrency(in.DeclaredValueCurrency) {
		add("declaredValueCurrency", "invalid")
	}
	for i, item := range cargo {
		itemPrefix := fmt.Sprintf("cargoItems[%d]", i)
		if _, category, _, err := validateCargoItem(item); err != nil {
			var appErr *apperrors.Error
			if errors.As(err, &appErr) {
				for _, f := range appErr.Fields {
					add(itemPrefix+"."+f.Field, f.Message)
				}
			}
		} else if (category == models.HandlingDangerousGoods || category == models.HandlingRestricted) &&
			strings.TrimSpace(item.HazardousClassification) == "" {
			add(itemPrefix+".hazardousClassification", "required_for_restricted_cargo")
		}
	}
	return out
}

// CreateForNewOrderTx inserts a DRAFT shipment and its cargo items for an
// order being created in the same transaction. The caller has already
// validated the input (ValidateForNewOrder) and inserted the order and the
// stops the shipment references, so the shipment is checked against those
// stops and nothing else; a failure rolls the whole order back.
func (s *Service) CreateForNewOrderTx(ctx context.Context, tx pgx.Tx, t tenant.Context, in CreateInput, cargo []AddCargoItemInput) (models.Shipment, error) {
	if err := s.requireWritable(); err != nil {
		return models.Shipment{}, err
	}
	if err := in.validate(); err != nil {
		return models.Shipment{}, err
	}
	shipment, err := s.opts.Repository.Create(ctx, tx, models.Shipment{
		ID: ids.New(repositories.PrefixShipment), OrganizationID: t.OrganizationID, BranchID: in.BranchID,
		OrderID: in.OrderID, OriginStopID: in.OriginStopID, DestinationStopID: in.DestinationStopID,
		CargoProfile: in.CargoProfile.Clone(), PassengerProfile: in.PassengerProfile.Clone(),
		RequiredVehicleClass:      strings.TrimSpace(in.RequiredVehicleClass),
		RequiredServiceCapability: strings.TrimSpace(in.RequiredServiceCapability),
		TemperatureRequirements:   in.TemperatureRequirements.Clone(),
		DeclaredValueAmountMinor:  in.DeclaredValueAmountMinor, DeclaredValueCurrency: in.DeclaredValueCurrency,
		Status: models.ShipmentDraft, CreatedBy: t.ActorID,
	})
	if err != nil {
		return models.Shipment{}, err
	}
	if err = s.opts.Audit.Record(ctx, tx, audit.EntryFromTenant(t, "shipments.shipment.created", "shipment", shipment.ID)); err != nil {
		return models.Shipment{}, err
	}
	if s.opts.Events != nil {
		if err = s.opts.Events.Publish(ctx, tx, "organization.shipments.shipment.created.v1", "shipment", shipment.ID, shipment.Version,
			t.OrganizationID, t.CorrelationID, map[string]any{"shipmentId": shipment.ID, "orderId": shipment.OrderID}); err != nil {
			return models.Shipment{}, err
		}
	}
	for _, item := range cargo {
		description, category, restrictedStatus, verr := validateCargoItem(item)
		if verr != nil {
			return models.Shipment{}, verr
		}
		created, err := s.opts.Repository.CreateCargoItem(ctx, tx, models.CargoItem{
			ID: ids.New(repositories.PrefixCargo), OrganizationID: t.OrganizationID, ShipmentID: shipment.ID,
			Description: description, Quantity: item.Quantity, Unit: strings.TrimSpace(item.Unit),
			HandlingCategory: category, HazardousClassification: strings.TrimSpace(item.HazardousClassification),
			TemperatureMin: item.TemperatureMin, TemperatureMax: item.TemperatureMax,
			TemperatureUnit:          strings.TrimSpace(item.TemperatureUnit),
			DeclaredValueAmountMinor: item.DeclaredValueAmountMinor, DeclaredValueCurrency: item.DeclaredValueCurrency,
			RestrictedItemStatus: restrictedStatus, CreatedBy: t.ActorID,
		})
		if err != nil {
			return models.Shipment{}, err
		}
		if err = s.opts.Audit.Record(ctx, tx, audit.EntryFromTenant(t, "shipments.cargo_item.created", "cargo_item", created.ID)); err != nil {
			return models.Shipment{}, err
		}
	}
	return shipment, nil
}
