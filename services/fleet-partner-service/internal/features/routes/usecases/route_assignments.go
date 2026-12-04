package usecases

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	dispatchmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/dispatch/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/routes/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// RouteAssignmentStore is the spec 57.5 route_assignments persistence the
// service needs. The PostgreSQL repository satisfies it.
type RouteAssignmentStore interface {
	ResolveAsset(ctx context.Context, q database.Querier, org, reference string) (string, error)
	InsertRouteAssignment(ctx context.Context, q database.Querier, v models.RouteAssignment) (models.RouteAssignment, error)
	GetRouteAssignment(ctx context.Context, q database.Querier, org, routeID string, lock bool) (models.RouteAssignment, error)
	RouteForStop(ctx context.Context, q database.Querier, org, stopID string) (string, error)
	UnacceptedStopAssignments(ctx context.Context, q database.Querier, org, routeID string) (int, error)
	SetRouteAssignmentStatus(ctx context.Context, q database.Querier, org, id, status string, at time.Time) (int64, error)
}

func (s *Service) assignmentStore() RouteAssignmentStore {
	store, _ := s.repo.(RouteAssignmentStore)
	return store
}

// recordRouteAssignment writes the publication's route assignment inside the
// publish transaction. The deadline is the earliest stop deadline: the
// provider has answered the route only when every stop is answered.
func (s *Service) recordRouteAssignment(ctx context.Context, tx pgx.Tx, route models.RoutePlan, deadline time.Time) (models.RouteAssignment, error) {
	store := s.assignmentStore()
	if store == nil {
		return models.RouteAssignment{}, errors.New("routes: route assignment store unavailable")
	}
	asset, err := store.ResolveAsset(ctx, tx, route.OrganizationID, route.VehicleOrTruckReference)
	if err != nil {
		return models.RouteAssignment{}, err
	}
	if deadline.IsZero() {
		deadline = s.o.Now().UTC().Add(30 * time.Minute)
	}
	return store.InsertRouteAssignment(ctx, tx, models.RouteAssignment{OrganizationID: route.OrganizationID,
		RoutePlanID: route.ID, MembershipID: route.ProviderMembershipID, AssetID: asset, ResponseDeadline: deadline})
}

// StopAssignmentDecided follows a route stop's private assignment outcome
// onto the route assignment, in the caller's transaction. outcome is ACCEPT,
// DECLINE or EXPIRED. One declined or expired stop ends the route
// assignment; it is accepted when no stop remains unaccepted.
func (s *Service) StopAssignmentDecided(ctx context.Context, tx pgx.Tx, org, stopID, outcome string, at time.Time) error {
	store := s.assignmentStore()
	if store == nil {
		return nil
	}
	routeID, err := store.RouteForStop(ctx, tx, org, stopID)
	if errors.Is(err, dispatchmodels.ErrNotFound) {
		return nil
	} else if err != nil {
		return err
	}
	ra, err := store.GetRouteAssignment(ctx, tx, org, routeID, true)
	if errors.Is(err, dispatchmodels.ErrNotFound) {
		return nil // published before route assignments existed
	} else if err != nil {
		return err
	}
	if ra.Status != models.RouteAssignmentPending {
		return nil
	}
	next := ""
	switch outcome {
	case "DECLINE":
		next = models.RouteAssignmentDeclined
	case "EXPIRED":
		next = models.RouteAssignmentExpired
	case "ACCEPT":
		open, err := store.UnacceptedStopAssignments(ctx, tx, org, routeID)
		if err != nil {
			return err
		}
		if open == 0 {
			next = models.RouteAssignmentAccepted
		}
	}
	if next == "" {
		return nil
	}
	version, err := store.SetRouteAssignmentStatus(ctx, tx, org, ra.ID, next, at)
	if err != nil {
		return err
	}
	return s.record(ctx, tx, tenant.Context{OrganizationID: org, ActorType: tenant.ActorTypePlatformService,
		ActorID: "route-assignment", CorrelationID: routeID}, "route_assignment.status_changed.v1", "route_assignment",
		ra.ID, version, map[string]any{"routeAssignmentId": ra.ID, "routePlanId": routeID, "status": next})
}

// cancelRouteAssignment closes a pending or accepted route assignment when
// its route is cancelled.
func (s *Service) cancelRouteAssignment(ctx context.Context, tx pgx.Tx, t tenant.Context, routeID string) error {
	store := s.assignmentStore()
	if store == nil {
		return nil
	}
	ra, err := store.GetRouteAssignment(ctx, tx, t.OrganizationID, routeID, true)
	if errors.Is(err, dispatchmodels.ErrNotFound) {
		return nil
	} else if err != nil {
		return err
	}
	if ra.Status != models.RouteAssignmentPending && ra.Status != models.RouteAssignmentAccepted {
		return nil
	}
	version, err := store.SetRouteAssignmentStatus(ctx, tx, t.OrganizationID, ra.ID, models.RouteAssignmentCancelled, s.o.Now().UTC())
	if err != nil {
		return err
	}
	return s.record(ctx, tx, t, "route_assignment.status_changed.v1", "route_assignment", ra.ID, version,
		map[string]any{"routeAssignmentId": ra.ID, "routePlanId": routeID, "status": models.RouteAssignmentCancelled})
}
