// Package usecases implements organization onboarding, lifecycle,
// verification, wallet provisioning, activation and closure.
package usecases

import (
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/models"
)

// ErrInvalidTransition is returned for a move the state machine forbids.
type ErrInvalidTransition = models.ErrInvalidTransition

// CanTransition reports whether a lifecycle move is allowed (Section 58.1;
// the matrix lives in models so the repository can enforce it as well).
func CanTransition(from string, to string) bool {
	return models.CanTransitionOrganization(from, to)
}

// RequireTransition validates a lifecycle move.
//
// Every status change must go through a named use case that calls this,
// locks the aggregate, bumps the version, appends status history, writes
// audit and emits an outbox event. The repository re-checks the same matrix,
// so no code path can write a forbidden status.
func RequireTransition(from string, to string) error {
	return models.RequireOrganizationTransition(from, to)
}

// IsOperational reports whether an organization may run corporate operations.
func IsOperational(status string) bool {
	return status == models.OrganizationStatusActive
}

// AcceptsOnboardingEdits reports whether onboarding fields may still change.
func AcceptsOnboardingEdits(status string) bool {
	switch status {
	case models.OrganizationStatusDraft,
		models.OrganizationStatusPendingReview,
		models.OrganizationStatusContactVerified,
		models.OrganizationStatusChangesRequired,
		models.OrganizationStatusRejected:
		return true
	default:
		return false
	}
}
