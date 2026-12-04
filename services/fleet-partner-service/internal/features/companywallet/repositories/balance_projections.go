package repositories

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
)

// Wallet balance projections (spec 57.7): one row per organization wallet
// and per provider sub-wallet, overwritten only by a newer or equal
// authoritative read.

// UpsertOrganizationWalletProjection records the organization wallet balance.
func (r *Repository) UpsertOrganizationWalletProjection(ctx context.Context, q database.Querier, organizationID, accountID, currency string, available, pending *int64, sourceVersion int64, lastEventID string) error {
	_, err := r.q(q).Exec(ctx, `INSERT INTO fleet_partner_organization_wallet_projections
		(organization_id,wallet_account_id,available_minor,pending_minor,currency,source_version,last_event_id)
		VALUES($1,$2,$3,$4,NULLIF($5,''),$6,NULLIF($7,''))
		ON CONFLICT (organization_id) DO UPDATE SET wallet_account_id=EXCLUDED.wallet_account_id,
		  available_minor=EXCLUDED.available_minor, pending_minor=EXCLUDED.pending_minor,
		  currency=COALESCE(EXCLUDED.currency, fleet_partner_organization_wallet_projections.currency),
		  source_version=EXCLUDED.source_version,
		  last_event_id=COALESCE(EXCLUDED.last_event_id, fleet_partner_organization_wallet_projections.last_event_id),
		  last_reconciled_at=now(), updated_at=now()
		WHERE fleet_partner_organization_wallet_projections.source_version <= EXCLUDED.source_version`,
		organizationID, accountID, available, pending, currency, sourceVersion, lastEventID)
	return err
}

// UpsertSubWalletProjection records a provider sub-wallet balance.
func (r *Repository) UpsertSubWalletProjection(ctx context.Context, q database.Querier, organizationID, membershipID, accountID, currency string, available, pending *int64, sourceVersion int64, lastEventID string) error {
	_, err := r.q(q).Exec(ctx, `INSERT INTO fleet_partner_provider_subwallet_projections
		(membership_id,organization_id,wallet_account_id,available_minor,pending_minor,currency,source_version,last_event_id)
		VALUES($1,$2,$3,$4,$5,NULLIF($6,''),$7,NULLIF($8,''))
		ON CONFLICT (membership_id) DO UPDATE SET wallet_account_id=EXCLUDED.wallet_account_id,
		  available_minor=EXCLUDED.available_minor, pending_minor=EXCLUDED.pending_minor,
		  currency=COALESCE(EXCLUDED.currency, fleet_partner_provider_subwallet_projections.currency),
		  source_version=EXCLUDED.source_version,
		  last_event_id=COALESCE(EXCLUDED.last_event_id, fleet_partner_provider_subwallet_projections.last_event_id),
		  last_reconciled_at=now(), updated_at=now()
		WHERE fleet_partner_provider_subwallet_projections.organization_id = EXCLUDED.organization_id
		  AND fleet_partner_provider_subwallet_projections.source_version <= EXCLUDED.source_version`,
		membershipID, organizationID, accountID, available, pending, currency, sourceVersion, lastEventID)
	return err
}

// BalanceProjection is a stored wallet balance.
type BalanceProjection struct {
	AvailableMinor, PendingMinor *int64
}

// OrganizationWalletBalance reads the organization's stored balance.
func (r *Repository) OrganizationWalletBalance(ctx context.Context, organizationID string) (BalanceProjection, bool, error) {
	var p BalanceProjection
	err := r.db.QueryRow(ctx, `SELECT available_minor,pending_minor FROM fleet_partner_organization_wallet_projections WHERE organization_id=$1`, organizationID).Scan(&p.AvailableMinor, &p.PendingMinor)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return p, false, nil
		}
		return p, false, err
	}
	return p, true, nil
}
