package app

import (
	"context"
	"fmt"

	"github.com/jackc/pgx/v5"

	ordersmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/models"
	ordersusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/usecases"
	packagesusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/usecases"
	shipmentsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/models"
	shipmentsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// OrdersNestedShipmentsAdapter creates the shipments, cargo items and
// packages of an order created in one command (Section 66 ORD-001) through
// the shipments and packages usecases, inside the order's transaction.
type OrdersNestedShipmentsAdapter struct {
	Shipments *shipmentsusecases.Service
	Packages  *packagesusecases.Service
}

// NewOrdersNestedShipmentsAdapter builds the adapter.
func NewOrdersNestedShipmentsAdapter(shipments *shipmentsusecases.Service, packages *packagesusecases.Service) OrdersNestedShipmentsAdapter {
	return OrdersNestedShipmentsAdapter{Shipments: shipments, Packages: packages}
}

func nestedShipmentInput(in ordersusecases.NestedShipmentInput) (shipmentsusecases.CreateInput, []shipmentsusecases.AddCargoItemInput) {
	cargo := make([]shipmentsusecases.AddCargoItemInput, 0, len(in.CargoItems))
	for _, c := range in.CargoItems {
		cargo = append(cargo, shipmentsusecases.AddCargoItemInput{Description: c.Description, Quantity: c.Quantity, Unit: c.Unit,
			HandlingCategory: c.HandlingCategory, HazardousClassification: c.HazardousClassification,
			DeclaredValueAmountMinor: c.DeclaredValueAmountMinor, DeclaredValueCurrency: c.DeclaredValueCurrency})
	}
	return shipmentsusecases.CreateInput{CargoProfile: shipmentsmodels.JSONMap(in.CargoProfile), RequiredVehicleClass: in.RequiredVehicleClass,
		RequiredServiceCapability: in.RequiredServiceCapability, DeclaredValueAmountMinor: in.DeclaredValueAmountMinor,
		DeclaredValueCurrency: in.DeclaredValueCurrency}, cargo
}

func nestedPackageInput(shipmentID string, p ordersusecases.NestedPackageInput) packagesusecases.CreateInput {
	return packagesusecases.CreateInput{ShipmentID: shipmentID, PackageType: p.PackageType, Length: p.Length, Width: p.Width, Height: p.Height,
		DimensionUnit: p.DimensionUnit, Weight: p.Weight, WeightUnit: p.WeightUnit, DeclaredValueAmountMinor: p.DeclaredValueAmountMinor,
		DeclaredValueCurrency: p.DeclaredValueCurrency, HandlingInstructions: p.HandlingInstructions}
}

// ValidateNested implements ordersusecases.NestedShipmentsPort.
func (a OrdersNestedShipmentsAdapter) ValidateNested(shipments []ordersusecases.NestedShipmentInput) []apperrors.FieldViolation {
	out := []apperrors.FieldViolation{}
	for i, sh := range shipments {
		prefix := fmt.Sprintf("shipments[%d]", i)
		input, cargo := nestedShipmentInput(sh)
		out = append(out, shipmentsusecases.ValidateForNewOrder(prefix, input, cargo)...)
		if len(sh.Packages) > 0 && a.Packages == nil {
			out = append(out, apperrors.FieldViolation{Field: prefix + ".packages", Message: "unsupported"})
		}
		for j, p := range sh.Packages {
			if err := packagesusecases.ValidateCreate(nestedPackageInput("", p)); err != nil {
				out = append(out, apperrors.FieldViolation{Field: fmt.Sprintf("%s.packages[%d]", prefix, j), Message: "invalid"})
			}
		}
	}
	return out
}

// CreateNestedTx implements ordersusecases.NestedShipmentsPort.
func (a OrdersNestedShipmentsAdapter) CreateNestedTx(ctx context.Context, tx pgx.Tx, t tenant.Context, order ordersmodels.Order, stops []ordersmodels.OrderStop, shipments []ordersusecases.NestedShipmentInput) error {
	if a.Shipments == nil {
		return apperrors.Unavailable("Shipment creation is unavailable.", nil)
	}
	for _, sh := range shipments {
		input, cargo := nestedShipmentInput(sh)
		input.BranchID, input.OrderID = order.BranchID, order.ID
		input.OriginStopID, input.DestinationStopID = stops[sh.OriginStopIndex].ID, stops[sh.DestinationStopIndex].ID
		created, err := a.Shipments.CreateForNewOrderTx(ctx, tx, t, input, cargo)
		if err != nil {
			return err
		}
		for _, p := range sh.Packages {
			if _, err = a.Packages.CreateTx(ctx, tx, t, nestedPackageInput(created.ID, p)); err != nil {
				return err
			}
		}
	}
	return nil
}
