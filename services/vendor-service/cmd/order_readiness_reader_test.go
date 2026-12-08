package main

import (
	readiness "cosmicforge/logistics/services/vendor-service/internal/features/fulfilment_readiness"
	orchestration "cosmicforge/logistics/services/vendor-service/internal/features/orchestration"
	"testing"
	"time"
)

func TestReadyOrderOpensPickupWithoutSeparatePreparationScreen(t *testing.T) {
	now := time.Now().UTC()
	for _, status := range []string{"READY", "READY_FOR_PICKUP"} {
		r := readyOrderForScheduling(readiness.Readiness{State: readiness.StateNotStarted}, status, now.Add(-time.Minute))
		if r.State != readiness.StateReady || r.PredictedReadyStart == nil {
			t.Fatalf("%s did not supply actual ready evidence", status)
		}
		decision := orchestration.PlanCommit(orchestration.CommitInput{Now: now, PredictedReadyStart: *r.PredictedReadyStart})
		if !decision.Due {
			t.Fatalf("%s still waiting for readiness", status)
		}
	}
}
func TestOrderSchedulingPreservesExplicitReadinessAndUnreadyOrders(t *testing.T) {
	now := time.Now().UTC()
	for _, state := range []readiness.State{readiness.StateBlocked, readiness.StateDelayed, readiness.StateCancelled, readiness.StatePreparing} {
		r := readyOrderForScheduling(readiness.Readiness{State: state}, "READY_FOR_PICKUP", now)
		if r.State != state || r.PredictedReadyStart != nil {
			t.Fatalf("overrode explicit %s readiness", state)
		}
	}
	for _, status := range []string{"CREATED", "PREPARING", "CANCELLED", "COMPLETED"} {
		r := readyOrderForScheduling(readiness.Readiness{State: readiness.StateNotStarted}, status, now)
		if r.State != readiness.StateNotStarted || r.PredictedReadyStart != nil {
			t.Fatalf("invented readiness for %s", status)
		}
	}
}
