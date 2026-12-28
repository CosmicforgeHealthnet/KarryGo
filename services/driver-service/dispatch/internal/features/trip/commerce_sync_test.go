package trip

import (
	"context"
	"net/http"
	"testing"

	"github.com/google/uuid"
)

type commerceSyncFake struct {
	synced   []string
	verified bool
}

func (f *commerceSyncFake) SyncCommerceTrip(_ context.Context, tripID string) error {
	f.synced = append(f.synced, tripID)
	return nil
}

func (f *commerceSyncFake) CommercePickupVerified(context.Context, string) (bool, error) {
	return f.verified, nil
}

// The rider's ordinary trip endpoints drive the commerce mission: arrive,
// start and complete each sync it, so Vendor hears arrival, pickup and
// delivery without the rider using separate commerce endpoints.
func TestTripLifecycleDrivesTheCommerceMission(t *testing.T) {
	env := newTripFGHEnv(t)
	sync := &commerceSyncFake{}
	env.svc.WithCommerceMissions(sync)
	providerID := uuid.NewString()
	tr := seedTrip(env, providerID, StatusAssigned)
	tok := env.token(t, providerID)

	checkStatus(t, env.doJSON(t, http.MethodPost, "/api/v1/provider/trips/"+tr.ID+"/arrived", tok), http.StatusOK)
	// seedTrip pre-verifies pickup; MarkArrived resets it, so verify again
	// the way the customer would before the rider starts.
	for i := range env.repo.trips {
		if env.repo.trips[i].ID == tr.ID {
			verified := env.repo.trips[i].ArrivedAt
			env.repo.trips[i].PickupCodeVerifiedAt = verified
		}
	}
	checkStatus(t, env.doJSON(t, http.MethodPost, "/api/v1/provider/trips/"+tr.ID+"/start", tok), http.StatusOK)
	seedProof(env, tr.ID)
	for i := range env.repo.trips {
		if env.repo.trips[i].ID == tr.ID {
			env.repo.trips[i].Status = StatusProofSubmitted
		}
	}
	checkStatus(t, env.doJSON(t, http.MethodPost, "/api/v1/provider/trips/"+tr.ID+"/complete", tok), http.StatusOK)

	if len(sync.synced) != 3 || sync.synced[0] != tr.ID || sync.synced[2] != tr.ID {
		t.Fatalf("commerce mission sync calls = %v, want arrive/start/complete for %s", sync.synced, tr.ID)
	}
}

// A store verifying the rider through the commerce pickup handover unblocks
// the ordinary trip start, exactly as a customer verification does.
func TestCommercePickupVerificationUnblocksTripStart(t *testing.T) {
	env := newTripFGHEnv(t)
	providerID := uuid.NewString()
	tr := seedTrip(env, providerID, StatusArrivedPickup)
	for i := range env.repo.trips {
		if env.repo.trips[i].ID == tr.ID {
			env.repo.trips[i].PickupCodeVerifiedAt = nil
		}
	}
	tok := env.token(t, providerID)
	sync := &commerceSyncFake{}
	env.svc.WithCommerceMissions(sync)
	checkStatus(t, env.doJSON(t, http.MethodPost, "/api/v1/provider/trips/"+tr.ID+"/start", tok), http.StatusConflict)

	sync.verified = true
	checkStatus(t, env.doJSON(t, http.MethodPost, "/api/v1/provider/trips/"+tr.ID+"/start", tok), http.StatusOK)
}
