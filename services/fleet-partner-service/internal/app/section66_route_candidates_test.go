package app

import (
	"testing"
	"time"

	dispatchmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/dispatch/models"
)

// TestSection66_ROUTE003_CandidateFactsKeepEachConstraintSeparate: the
// route candidate gate no longer collapses every check into one eligibility
// bit. A vehicle too small for the load reports CAPACITY_EXCEEDED (and
// only that), restricted cargo reports CARGO_RESTRICTED, and a provider
// failing eligibility does not masquerade as a capacity or cargo problem.
func TestSection66_ROUTE003_CandidateFactsKeepEachConstraintSeparate(t *testing.T) {
	base := dispatchmodels.CandidateFact{ProviderID: "p", ProviderMembershipID: "m", VehicleReference: "v", ExecutionService: "DISPATCH",
		MembershipActive: true, ProviderActive: true, CapabilityMatch: true, BranchAllowed: true, ActiveWorkFree: true}
	blocks := func(v section16Verdicts) []string {
		c := dispatchmodels.ScoreCandidate("org", "brn", "ROUTE", "rte", v.candidate(base), time.Now(), time.Minute)
		return c.HardBlocks
	}
	all := section16Verdicts{eligibility: true, safety: true, workforce: true, vehicle: true, capacity: true, cargo: true}
	if b := blocks(all); len(b) != 0 {
		t.Fatalf("all gates pass: blocks = %v", b)
	}

	vehicle, capacity := section16AssetVerdict([]string{"ASSET_CAPACITY_INSUFFICIENT"}, false)
	small := all
	small.vehicle, small.capacity = vehicle, capacity
	if b := blocks(small); len(b) != 1 || b[0] != "CAPACITY_EXCEEDED" {
		t.Fatalf("undersized vehicle: blocks = %v, want only CAPACITY_EXCEEDED", b)
	}
	vehicle, capacity = section16AssetVerdict([]string{"ASSET_UNDER_MAINTENANCE"}, false)
	if vehicle || !capacity {
		t.Fatalf("maintenance block: vehicle=%v capacity=%v", vehicle, capacity)
	}
	vehicle, capacity = section16AssetVerdict(nil, false)
	if vehicle || !capacity {
		t.Fatalf("asset authority error must not pass the vehicle: vehicle=%v capacity=%v", vehicle, capacity)
	}

	cargo := all
	cargo.cargo = false
	if b := blocks(cargo); len(b) != 1 || b[0] != "CARGO_RESTRICTED" {
		t.Fatalf("restricted cargo: blocks = %v, want only CARGO_RESTRICTED", b)
	}
	ineligible := all
	ineligible.eligibility = false
	b := blocks(ineligible)
	for _, block := range b {
		if block == "CAPACITY_EXCEEDED" || block == "CARGO_RESTRICTED" {
			t.Fatalf("an ineligible provider reported %s: %v", block, b)
		}
	}
	if len(b) != 1 || b[0] != "PROVIDER_UNAVAILABLE" {
		t.Fatalf("ineligible provider: blocks = %v", b)
	}
	unsafe := all
	unsafe.safety = false
	if b := blocks(unsafe); len(b) != 1 || b[0] != "SAFETY_BLOCK" {
		t.Fatalf("restricted provider: blocks = %v", b)
	}
}
