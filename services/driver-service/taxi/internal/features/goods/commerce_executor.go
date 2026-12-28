package goods

import (
	"context"
	"errors"
	"strings"

	"cosmicforge/logistics/shared/go/providercompat"
)

// DeliveryExecutor is who completed a Taxi Goods commerce delivery: an
// independent provider (paid directly by Wallet's delivery release) or an
// organization-managed one (settled through Fleet; never paid directly).
type DeliveryExecutor struct {
	ProviderID     string
	Managed        bool
	OrganizationID string
	MembershipID   string
}

const (
	executorModeIndependent = "INDEPENDENT"
	executorModeManaged     = "ORGANIZATION_MANAGED"
)

// ErrExecutorUnknown means the executor of a completed mission could not be
// established. The settlement is deferred and retried; it is never assumed
// independent, because paying the wrong party cannot be taken back and a
// deferred release can.
var ErrExecutorUnknown = errors.New("taxi goods delivery executor is not yet known")

// executorStore persists the executor of a completed mission. Recording is
// first-writer-wins: once a mission's executor is recorded it never changes,
// so every settlement retry tells Wallet the same thing.
type executorStore interface {
	RecordedCommerceExecutor(ctx context.Context, missionID string) (DeliveryExecutor, bool, error)
	RecordCommerceExecutor(ctx context.Context, missionID string, executor DeliveryExecutor) (DeliveryExecutor, error)
}

// resolveCommerceExecutor returns the recorded executor of a completed
// mission, establishing and recording it the first time.
//
// A Taxi Goods mission carries no execution binding of its own, so the
// provider who completed it is classified once, at settlement (moments after
// completion), and the answer is then fixed on the mission. Without a Fleet
// corporate-context reader the deployment has no organization-managed
// providers at all, so the provider is independent by construction -- the
// same convention every Taxi corporate gate follows. A reader that is
// configured but cannot answer defers the settlement; it is never read as
// "independent".
func resolveCommerceExecutor(ctx context.Context, mission Mission, store executorStore, corporate providercompat.CorporateContextReader) (DeliveryExecutor, error) {
	if store == nil {
		return DeliveryExecutor{}, ErrExecutorUnknown
	}
	if recorded, found, err := store.RecordedCommerceExecutor(ctx, mission.ID); err != nil {
		return DeliveryExecutor{}, err
	} else if found {
		return recorded, nil
	}
	providerID := strings.TrimSpace(mission.ProviderID)
	if providerID == "" {
		return DeliveryExecutor{}, ErrExecutorUnknown
	}
	executor := DeliveryExecutor{ProviderID: providerID}
	if corporate != nil {
		corp, err := corporate.ReadCorporateContext(ctx, "TAXI", providerID)
		if err != nil {
			return DeliveryExecutor{}, errors.Join(ErrExecutorUnknown, err)
		}
		if corp.IsManagedProvider {
			executor.Managed = true
			executor.OrganizationID = strings.TrimSpace(corp.OrganizationID)
			executor.MembershipID = strings.TrimSpace(corp.MembershipID)
			if executor.OrganizationID == "" || executor.MembershipID == "" {
				// A managed provider that does not name its organization
				// cannot be settled by anyone; refuse rather than guess.
				return DeliveryExecutor{}, errors.Join(ErrExecutorUnknown, errors.New("managed provider has no organization binding"))
			}
		}
	}
	return store.RecordCommerceExecutor(ctx, mission.ID, executor)
}

// settleCommerceMission pays a completed Taxi Goods commerce delivery. The
// executor is recorded on every Vendor order's Wallet allocation before any
// release; an organization-managed provider is never released to directly
// (recording the executor closes Wallet's direct path and Fleet settles the
// split through the managed commerce release).
func settleCommerceMission(ctx context.Context, mission Mission, store executorStore, corporate providercompat.CorporateContextReader, settlement SettlementAuthority) error {
	if settlement == nil {
		return ErrUnavailable
	}
	executor, err := resolveCommerceExecutor(ctx, mission, store, corporate)
	if err != nil {
		return err
	}
	var failed error
	for _, vendor := range mission.VendorOrderRefs {
		if err = settlement.SetCommerceDeliveryExecutor(ctx, vendor, executor); err != nil {
			failed = errors.Join(failed, err)
			continue
		}
		if executor.Managed {
			continue
		}
		if err = settlement.ReleaseCommerceDelivery(ctx, mission.ParentOrderRef, vendor, executor.ProviderID, mission.ID); err != nil {
			failed = errors.Join(failed, err)
		}
	}
	return failed
}
