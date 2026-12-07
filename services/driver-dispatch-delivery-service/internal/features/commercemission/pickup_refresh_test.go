package commercemission

import (
	"testing"
	"time"
)

func TestPickupCredentialRefreshPreservesArrivalDeadlineAndCustody(t *testing.T) {
	cutoff := time.Now().UTC()
	for _, tc := range []struct {
		name, status, state string
		now                 time.Time
		allowed             bool
	}{
		{"first arrival within window", "AWAITING_PICKUP", "ASSIGNED", cutoff, true},
		{"late first arrival", "AWAITING_PICKUP", "ASSIGNED", cutoff.Add(time.Second), false},
		{"arrived rider refresh after expiry", "ARRIVED", "PICKING_UP", cutoff.Add(time.Hour), true},
		{"cancelled mission cannot reopen", "ARRIVED", "CANCELLED", cutoff.Add(time.Second), false},
		{"completed stop cannot reopen", "PICKED_UP", "IN_TRANSIT", cutoff.Add(-time.Second), false},
		{"verified pickup cannot rotate code", "READY_FOR_HANDOVER", "PICKING_UP", cutoff.Add(-time.Second), false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			err := validatePickupCredentialRefresh(tc.status, tc.state, cutoff, tc.now)
			if (err == nil) != tc.allowed {
				t.Fatalf("allowed=%v error=%v", tc.allowed, err)
			}
		})
	}
}
