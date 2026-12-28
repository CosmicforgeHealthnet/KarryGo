package goods

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
)

// RecordedCommerceExecutor reads the executor recorded on a completed
// mission. found=false means it has not been resolved yet.
func (r *Repository) RecordedCommerceExecutor(ctx context.Context, missionID string) (DeliveryExecutor, bool, error) {
	var mode, providerID, organizationID, membershipID string
	err := r.db.QueryRow(ctx, `SELECT COALESCE(executor_mode,''),COALESCE(executor_provider_id,''),COALESCE(executor_organization_id,''),COALESCE(executor_membership_id,'')
		FROM taxi_goods_missions WHERE id=$1::uuid AND status='COMPLETED'`, missionID).
		Scan(&mode, &providerID, &organizationID, &membershipID)
	if errors.Is(err, pgx.ErrNoRows) {
		return DeliveryExecutor{}, false, ErrExecutorUnknown
	}
	if err != nil {
		return DeliveryExecutor{}, false, err
	}
	switch mode {
	case "":
		return DeliveryExecutor{}, false, nil
	case executorModeIndependent:
		return DeliveryExecutor{ProviderID: providerID}, true, nil
	case executorModeManaged:
		return DeliveryExecutor{ProviderID: providerID, Managed: true, OrganizationID: organizationID, MembershipID: membershipID}, true, nil
	default:
		return DeliveryExecutor{}, false, errors.New("taxi goods mission has an unrecognised executor mode")
	}
}

// RecordCommerceExecutor records the executor of a completed mission, first
// writer wins: a concurrent or later resolution never overwrites it, and the
// value actually stored is returned so every caller acts on the same answer.
// The provider is pinned to the mission's own provider_id, so the executor
// can only ever name the provider who completed the mission.
func (r *Repository) RecordCommerceExecutor(ctx context.Context, missionID string, executor DeliveryExecutor) (DeliveryExecutor, error) {
	mode := executorModeIndependent
	var organizationID, membershipID any
	if executor.Managed {
		mode = executorModeManaged
		organizationID, membershipID = executor.OrganizationID, executor.MembershipID
	}
	if _, err := r.db.Exec(ctx, `UPDATE taxi_goods_missions
		SET executor_mode=$2,executor_provider_id=$3,executor_organization_id=$4,executor_membership_id=$5,executor_recorded_at=now(),updated_at=now()
		WHERE id=$1::uuid AND status='COMPLETED' AND executor_mode IS NULL AND provider_id::text=$3`,
		missionID, mode, executor.ProviderID, organizationID, membershipID); err != nil {
		return DeliveryExecutor{}, err
	}
	recorded, found, err := r.RecordedCommerceExecutor(ctx, missionID)
	if err != nil {
		return DeliveryExecutor{}, err
	}
	if !found {
		return DeliveryExecutor{}, ErrExecutorUnknown
	}
	return recorded, nil
}
