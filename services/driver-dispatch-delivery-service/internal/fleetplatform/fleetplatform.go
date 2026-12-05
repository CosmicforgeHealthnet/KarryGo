// Package fleetplatform is dispatch's producer of Fleet platform events
// (X4, Fleet gap 60-2): provider.availability.changed,
// provider.verification.changed and vehicle.verification.changed for riders
// actively linked to a Fleet organization. Repositories record the event in
// the transaction that changes the state (shared/go/fleetevents.PlatformOutbox
// over dispatch_fleet_platform_outbox) and the shared signed relay delivers
// them to Fleet's /internal/fleet-partner/v1/platform-events.
package fleetplatform

import (
	"context"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/fleetevents"
)

// Tables owned by migration 000083.
const (
	OutboxTable  = "dispatch_fleet_platform_outbox"
	VersionTable = "dispatch_fleet_platform_event_versions"
)

// LinkedOrganizationsSQL returns the Fleet organizations a rider is actively
// linked to, as one text[] (empty when none).
const LinkedOrganizationsSQL = `SELECT COALESCE(array_agg(DISTINCT organization_id ORDER BY organization_id), '{}'::text[])
	FROM dispatch_organization_provider_links WHERE provider_id = $1::uuid AND state = 'ACTIVE'`

// Producer builds the dispatch producer for the given caller name.
func Producer(caller string) (*fleetevents.PlatformOutbox, error) {
	return fleetevents.NewPlatformOutbox(caller, OutboxTable, VersionTable)
}

// AvailabilityState maps a rider's availability row onto the normalized
// state: not cleared to go online is UNAVAILABLE; online and busy are ONLINE.
func AvailabilityState(status string, verifiedToGoOnline bool) string {
	switch {
	case !verifiedToGoOnline:
		return fleetevents.AvailabilityUnavailable
	case status == "online" || status == "busy":
		return fleetevents.AvailabilityOnline
	default:
		return fleetevents.AvailabilityOffline
	}
}

// EmitProvider records one provider event for every linked organization.
func EmitProvider(ctx context.Context, p *fleetevents.PlatformOutbox, q fleetevents.Querier, eventType, providerID, state, reason string) error {
	if p == nil || state == "" {
		return nil
	}
	return p.EmitForLinkedOrganizations(ctx, q, LinkedOrganizationsSQL, []any{providerID}, fleetevents.PlatformEvent{
		EventType: eventType, SubjectReference: providerID, ProviderID: providerID, State: state, ReasonCode: reason})
}

// EmitVehicle records vehicle.verification.changed for a bike, for every
// organization its rider is linked to.
func EmitVehicle(ctx context.Context, p *fleetevents.PlatformOutbox, q fleetevents.Querier, providerID, bikeID, state, reason string) error {
	if p == nil || state == "" {
		return nil
	}
	return p.EmitForLinkedOrganizations(ctx, q, LinkedOrganizationsSQL, []any{providerID}, fleetevents.PlatformEvent{
		EventType: fleetevents.EventVehicleVerificationChanged, SubjectReference: bikeID, VehicleID: bikeID, ProviderID: providerID,
		State: state, ReasonCode: reason})
}

// StartRelay runs the signed relay until ctx ends.
func StartRelay(ctx context.Context, p *fleetevents.PlatformOutbox, db *pgxpool.Pool, fleetURL string, secret []byte, onError func(error)) error {
	relay, err := p.Relay(db, fleetURL, secret, 0, onError)
	if err != nil {
		return err
	}
	go func() { _ = relay.Run(ctx) }()
	return nil
}
