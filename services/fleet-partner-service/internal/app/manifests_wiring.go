package app

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	manifestsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/manifests/repositories"
	manifestsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/manifests/usecases"
	ordersrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/repositories"
	packagesrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/packages/repositories"
	shipmentsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/models"
	shipmentsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/shipments/repositories"
)

type manifestResourcesAdapter struct {
	packages  *packagesrepos.Repository
	shipments *shipmentsrepos.Repository
	orders    *ordersrepos.Repository
}

func (a manifestResourcesAdapter) Resolve(ctx context.Context, q database.Querier, org, kind, id string) (manifestsusecases.ResourceInfo, error) {
	switch kind {
	case "PACKAGE":
		p, err := a.packages.Get(ctx, q, org, id)
		return manifestsusecases.ResourceInfo{ID: p.ID, ShipmentID: p.ShipmentID, BranchID: p.BranchID}, err
	case "SHIPMENT":
		s, err := a.shipments.Get(ctx, q, org, id)
		return manifestsusecases.ResourceInfo{ID: s.ID, ShipmentID: s.ID, BranchID: s.BranchID}, err
	case "ORDER_STOP":
		s, err := a.orders.GetStop(ctx, q, org, id)
		if errors.Is(err, ordersrepos.ErrNotFound) {
			return manifestsusecases.ResourceInfo{}, err
		}
		return manifestsusecases.ResourceInfo{ID: s.ID}, err
	}
	return manifestsusecases.ResourceInfo{}, errors.New("unsupported resource")
}

func BuildManifestsService(cfg config.Config, pool *pgxpool.Pool, publisher *events.DomainPublisher) *manifestsusecases.Service {
	return manifestsusecases.NewService(manifestsusecases.Options{Pool: pool, Repository: manifestsrepos.NewRepository(pool), Resources: manifestResourcesAdapter{packagesrepos.NewRepository(pool), shipmentsrepos.NewRepository(pool), ordersrepos.NewRepository(pool)}, Events: publisher, Shipments: NewShipmentManifestAdapter(ordersrepos.NewRepository(pool), shipmentsrepos.NewRepository(pool), publisher), Flags: manifestsusecases.Flags{Enabled: cfg.ManifestsEnabled, WritesEnabled: cfg.ManifestsWritesEnabled, KillSwitch: cfg.ManifestsKillSwitch || cfg.IntegrationsKillSwitch}})
}

// shipmentManifestAdapter moves a shipment carried by a closed manifest to
// MANIFESTED (Section 58.6) with history, audit and outbox event; a
// shipment already past that point is left alone.
type shipmentManifestAdapter struct{ w lifecycleWriter }

// NewShipmentManifestAdapter builds the manifests -> shipments port.
func NewShipmentManifestAdapter(orders *ordersrepos.Repository, shipments *shipmentsrepos.Repository,
	events lifecyclePublisher) manifestsusecases.ShipmentManifestPort {
	return shipmentManifestAdapter{w: newLifecycleWriter(orders, shipments, events)}
}

func (a shipmentManifestAdapter) MarkManifested(ctx context.Context, tx pgx.Tx, organizationID, shipmentID,
	manifestID, actorType, actorID, correlationID string) error {
	shipment, err := a.w.shipments.Lock(ctx, tx, organizationID, shipmentID)
	if err != nil {
		return err
	}
	if !shipmentsmodels.CanTransitionShipment(shipment.Status, shipmentsmodels.ShipmentManifested) {
		return nil
	}
	_, err = a.w.moveShipment(ctx, tx, lifecycleActor{organizationID: organizationID, actorType: actorType,
		actorID: actorID, correlationID: correlationID}, shipment, shipmentsmodels.ShipmentManifested,
		"MANIFEST_CLOSED:"+manifestID, "organization.shipments.shipment.manifested.v1")
	return err
}
