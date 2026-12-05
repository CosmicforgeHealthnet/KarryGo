package adminowner

import "testing"

// knownOverCap lists pre-existing definitions that exceed the snapshot caps
// and must be split by their owner. The test fails if one of them is fixed
// (remove it here) or if any other definition exceeds a cap.
var knownOverCap = map[string]bool{
	"payment-wallet-service/commerce-allocations": true, // 17 counters
}

// Every owner definition must fit the pinned OwnerResourcesSnapshot item
// caps (maxItems 16 for dimensions, counters and references); a record that
// exceeds them is refused by every client validating the v1 schema.
func TestEveryOwnerDefinitionFitsTheSnapshotCaps(t *testing.T) {
	for _, profile := range Profiles() {
		for kind, d := range profile.Definitions {
			key := profile.Owner + "/" + kind
			over := len(d.Dimensions) > SnapshotCap || len(d.Counters) > SnapshotCap || len(d.References) > SnapshotCap
			if over != knownOverCap[key] {
				t.Errorf("%s: over cap=%v (allowlisted=%v): %d dimensions, %d counters, %d references", key, over, knownOverCap[key], len(d.Dimensions), len(d.Counters), len(d.References))
			}
		}
	}
}

// Referral has no exceptions.
func TestReferralDefinitionsFitTheSnapshotCaps(t *testing.T) {
	for kind, d := range ReferralProfile().Definitions {
		if len(d.Dimensions) > SnapshotCap || len(d.Counters) > SnapshotCap || len(d.References) > SnapshotCap {
			t.Errorf("referral %s: %d dimensions, %d counters, %d references", kind, len(d.Dimensions), len(d.Counters), len(d.References))
		}
	}
}
