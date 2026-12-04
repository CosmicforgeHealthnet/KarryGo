package usecases

import (
	"testing"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/models"
)

// TestBranchLifecycleEvent proves only a move between ACTIVE and INACTIVE is
// a branch lifecycle fact (X3, Section 61.1).
func TestBranchLifecycleEvent(t *testing.T) {
	cases := []struct{ from, to, want string }{
		{models.BranchStatusActive, models.BranchStatusInactive, "branch.deactivated.v1"},
		{models.BranchStatusInactive, models.BranchStatusActive, "branch.activated.v1"},
		{models.BranchStatusActive, models.BranchStatusActive, ""},
		{models.BranchStatusInactive, models.BranchStatusInactive, ""},
	}
	for _, c := range cases {
		if got := branchLifecycleEvent(c.from, c.to); got != c.want {
			t.Errorf("%s -> %s = %q, want %q", c.from, c.to, got, c.want)
		}
	}
}

// TestVerificationEventType proves each relayed verification decision maps
// onto its Section 61.6 name (X3).
func TestVerificationEventType(t *testing.T) {
	cases := []struct{ raw, want string }{
		{"PENDING", "verification.processing.v1"},
		{"VERIFIED", "verification.approved.v1"},
		{"CHANGES_REQUIRED", "verification.rejected.v1"},
		{"REJECTED", "verification.rejected.v1"},
		{"SUSPENDED", "verification.revoked.v1"},
		{"SOMETHING_ELSE", ""},
	}
	for _, c := range cases {
		if got := VerificationEventType(MapVerificationStatus(c.raw), c.raw); got != c.want {
			t.Errorf("%s = %q, want %q", c.raw, got, c.want)
		}
	}
}
