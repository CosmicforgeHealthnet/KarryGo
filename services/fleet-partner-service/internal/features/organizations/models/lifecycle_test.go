package models

import "testing"

// TestOrganizationTransitionMatrix pins every Section 58.1 move: each listed
// pair must be allowed and every other pair among the known states refused.
func TestOrganizationTransitionMatrix(t *testing.T) {
	allowed := map[[2]string]bool{
		{OrganizationStatusDraft, OrganizationStatusContactVerified}:             true,
		{OrganizationStatusDraft, OrganizationStatusBusinessSubmitted}:           true,
		{OrganizationStatusDraft, OrganizationStatusArchived}:                    true,
		{OrganizationStatusPendingReview, OrganizationStatusContactVerified}:     true,
		{OrganizationStatusPendingReview, OrganizationStatusBusinessSubmitted}:   true,
		{OrganizationStatusPendingReview, OrganizationStatusArchived}:            true,
		{OrganizationStatusContactVerified, OrganizationStatusBusinessSubmitted}: true,
		{OrganizationStatusContactVerified, OrganizationStatusArchived}:          true,
		{OrganizationStatusBusinessSubmitted, OrganizationStatusUnderReview}:     true,
		{OrganizationStatusBusinessSubmitted, OrganizationStatusChangesRequired}: true,
		{OrganizationStatusBusinessSubmitted, OrganizationStatusRejected}:        true,
		{OrganizationStatusUnderReview, OrganizationStatusActive}:                true,
		{OrganizationStatusUnderReview, OrganizationStatusChangesRequired}:       true,
		{OrganizationStatusUnderReview, OrganizationStatusRejected}:              true,
		{OrganizationStatusChangesRequired, OrganizationStatusBusinessSubmitted}: true,
		{OrganizationStatusRejected, OrganizationStatusBusinessSubmitted}:        true,
		{OrganizationStatusRejected, OrganizationStatusArchived}:                 true,
		{OrganizationStatusActive, OrganizationStatusRestricted}:                 true,
		{OrganizationStatusActive, OrganizationStatusSuspended}:                  true,
		{OrganizationStatusActive, OrganizationStatusClosurePending}:             true,
		{OrganizationStatusRestricted, OrganizationStatusActive}:                 true,
		{OrganizationStatusRestricted, OrganizationStatusSuspended}:              true,
		{OrganizationStatusRestricted, OrganizationStatusClosurePending}:         true,
		{OrganizationStatusSuspended, OrganizationStatusActive}:                  true,
		{OrganizationStatusSuspended, OrganizationStatusClosurePending}:          true,
		{OrganizationStatusClosurePending, OrganizationStatusClosed}:             true,
		{OrganizationStatusClosurePending, OrganizationStatusActive}:             true,
		{OrganizationStatusClosurePending, OrganizationStatusRestricted}:         true,
		{OrganizationStatusClosurePending, OrganizationStatusSuspended}:          true,
	}
	states := []string{
		OrganizationStatusDraft, OrganizationStatusPendingReview, OrganizationStatusContactVerified,
		OrganizationStatusBusinessSubmitted, OrganizationStatusUnderReview, OrganizationStatusChangesRequired,
		OrganizationStatusRejected, OrganizationStatusActive, OrganizationStatusRestricted,
		OrganizationStatusSuspended, OrganizationStatusClosurePending, OrganizationStatusClosed,
		OrganizationStatusArchived,
	}
	for _, from := range states {
		for _, to := range states {
			want := allowed[[2]string{from, to}]
			if got := CanTransitionOrganization(from, to); got != want {
				t.Errorf("%s -> %s allowed = %v, want %v", from, to, got, want)
			}
			if err := RequireOrganizationTransition(from, to); (err == nil) != want {
				t.Errorf("RequireOrganizationTransition(%s, %s) = %v", from, to, err)
			}
		}
	}
	// Direct close without the closure workflow is refused.
	if CanTransitionOrganization(OrganizationStatusActive, OrganizationStatusClosed) {
		t.Fatal("ACTIVE -> CLOSED must go through CLOSURE_PENDING")
	}
	for _, status := range []string{OrganizationStatusActive, OrganizationStatusRestricted, OrganizationStatusSuspended} {
		if !ClosableOrganizationStatus(status) {
			t.Errorf("%s must be closable", status)
		}
	}
	for _, status := range []string{OrganizationStatusDraft, OrganizationStatusPendingReview, OrganizationStatusUnderReview, OrganizationStatusClosed} {
		if ClosableOrganizationStatus(status) {
			t.Errorf("%s must not be closable", status)
		}
	}
}
