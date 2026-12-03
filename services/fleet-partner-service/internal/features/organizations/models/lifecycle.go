package models

import "fmt"

// Section 58.1 organization statuses added by migration 000107.
const (
	OrganizationStatusRejected       = "REJECTED"
	OrganizationStatusRestricted     = "RESTRICTED"
	OrganizationStatusClosurePending = "CLOSURE_PENDING"
)

// organizationTransitions is the Section 58.1 organization state machine.
//
//	DRAFT -> CONTACT_VERIFIED -> BUSINESS_SUBMITTED (submitted) -> UNDER_REVIEW -> ACTIVE | REJECTED
//	DRAFT -> BUSINESS_SUBMITTED (contact verification is optional for submission)
//	UNDER_REVIEW | BUSINESS_SUBMITTED -> CHANGES_REQUIRED -> BUSINESS_SUBMITTED
//	REJECTED -> BUSINESS_SUBMITTED (resubmission)
//	ACTIVE -> RESTRICTED -> ACTIVE
//	ACTIVE | RESTRICTED -> SUSPENDED -> ACTIVE
//	ACTIVE | RESTRICTED | SUSPENDED -> CLOSURE_PENDING -> CLOSED
//	CLOSURE_PENDING -> ACTIVE | RESTRICTED | SUSPENDED (closure request rejected; restores the prior state)
//
// PENDING_REVIEW is the Sections 3-7 synonym of DRAFT and stays valid for
// existing rows. There is no immediate-delete state: closure is a workflow.
var organizationTransitions = map[string]map[string]bool{
	OrganizationStatusDraft: {
		OrganizationStatusContactVerified:   true,
		OrganizationStatusBusinessSubmitted: true,
		OrganizationStatusArchived:          true,
	},
	OrganizationStatusPendingReview: {
		OrganizationStatusContactVerified:   true,
		OrganizationStatusBusinessSubmitted: true,
		OrganizationStatusArchived:          true,
	},
	OrganizationStatusContactVerified: {
		OrganizationStatusBusinessSubmitted: true,
		OrganizationStatusArchived:          true,
	},
	OrganizationStatusBusinessSubmitted: {
		OrganizationStatusUnderReview:     true,
		OrganizationStatusChangesRequired: true,
		OrganizationStatusRejected:        true,
	},
	OrganizationStatusUnderReview: {
		OrganizationStatusActive:          true,
		OrganizationStatusChangesRequired: true,
		OrganizationStatusRejected:        true,
	},
	OrganizationStatusChangesRequired: {
		OrganizationStatusBusinessSubmitted: true,
	},
	OrganizationStatusRejected: {
		OrganizationStatusBusinessSubmitted: true,
		OrganizationStatusArchived:          true,
	},
	OrganizationStatusActive: {
		OrganizationStatusRestricted:     true,
		OrganizationStatusSuspended:      true,
		OrganizationStatusClosurePending: true,
	},
	OrganizationStatusRestricted: {
		OrganizationStatusActive:         true,
		OrganizationStatusSuspended:      true,
		OrganizationStatusClosurePending: true,
	},
	OrganizationStatusSuspended: {
		OrganizationStatusActive:         true,
		OrganizationStatusClosurePending: true,
	},
	OrganizationStatusClosurePending: {
		OrganizationStatusClosed:     true,
		OrganizationStatusActive:     true,
		OrganizationStatusRestricted: true,
		OrganizationStatusSuspended:  true,
	},
	OrganizationStatusClosed:   {},
	OrganizationStatusArchived: {},
}

// ErrInvalidTransition is returned for a move the state machine forbids.
type ErrInvalidTransition struct {
	From string
	To   string
}

func (e ErrInvalidTransition) Error() string {
	return fmt.Sprintf("organizations: transition %s -> %s is not allowed", e.From, e.To)
}

// CanTransitionOrganization reports whether a lifecycle move is allowed.
func CanTransitionOrganization(from, to string) bool {
	return from != to && organizationTransitions[from][to]
}

// RequireOrganizationTransition validates a lifecycle move.
func RequireOrganizationTransition(from, to string) error {
	if !CanTransitionOrganization(from, to) {
		return ErrInvalidTransition{From: from, To: to}
	}
	return nil
}

// ClosableOrganizationStatus reports whether a closure request may be opened.
func ClosableOrganizationStatus(status string) bool {
	return CanTransitionOrganization(status, OrganizationStatusClosurePending)
}
