package availabilityrepositories

import (
	"context"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/fleetevents"
)

// AuthorityStore is the durable availability source used by eligibility.
// Redis remains only the short-lived geospatial/matching accelerator.
type AuthorityStore interface {
	SetAuthorityState(context.Context, string, string, bool, string) error
}
type PostgresAuthorityStore struct {
	db       *pgxpool.Pool
	platform *fleetevents.PlatformOutbox
}

func NewPostgresAuthorityStore(db *pgxpool.Pool) *PostgresAuthorityStore {
	return &PostgresAuthorityStore{db: db}
}

// WithPlatformEvents makes every state change also record
// provider.availability.changed for each Fleet organization the provider is
// actively linked to, in the same transaction (X4, Fleet gap 60-2). nil
// keeps the store silent.
func (s *PostgresAuthorityStore) WithPlatformEvents(p *fleetevents.PlatformOutbox) *PostgresAuthorityStore {
	s.platform = p
	return s
}

func (s *PostgresAuthorityStore) SetAuthorityState(ctx context.Context, providerID, state string, shift bool, reason string) error {
	return pgx.BeginFunc(ctx, s.db, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO hauling_provider_availability(provider_id,state,shift_open,changed_by,reason_code) VALUES($1,$2,$3,'provider',$4) ON CONFLICT(provider_id) DO UPDATE SET state=excluded.state,shift_open=excluded.shift_open,version=hauling_provider_availability.version+1,changed_at=now(),changed_by=excluded.changed_by,reason_code=excluded.reason_code`, providerID, state, shift, reason); err != nil {
			return err
		}
		if s.platform == nil {
			return nil
		}
		orgs, err := ActiveProviderOrganizations(ctx, tx, providerID)
		if err != nil {
			return err
		}
		return s.platform.EmitForOrganizations(ctx, tx, orgs, fleetevents.PlatformEvent{
			EventType: fleetevents.EventProviderAvailabilityChanged, SubjectReference: providerID, ProviderID: providerID,
			State: PlatformAvailabilityState(state), ReasonCode: reason})
	})
}

// PlatformAvailabilityState maps hauling's availability authority states
// onto the normalized platform states. ON_JOB is still online.
func PlatformAvailabilityState(state string) string {
	switch state {
	case "AVAILABLE", "ON_JOB":
		return fleetevents.AvailabilityOnline
	case "SUSPENDED":
		return fleetevents.AvailabilityUnavailable
	default:
		return fleetevents.AvailabilityOffline
	}
}

// ActiveProviderOrganizations lists the Fleet organizations a hauling
// provider is actively linked to.
func ActiveProviderOrganizations(ctx context.Context, q pgx.Tx, providerID string) ([]string, error) {
	rows, err := q.Query(ctx, `SELECT organization_id FROM hauling_organization_provider_links WHERE provider_id::text=$1 AND state='ACTIVE' ORDER BY organization_id`, providerID)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowTo[string])
}
