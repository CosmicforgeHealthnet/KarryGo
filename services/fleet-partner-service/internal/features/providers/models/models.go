// Package models holds organization-managed provider domain models.
//
// Provider identity, authentication and platform status are owned by the
// driver services. Everything here is the organization's relationship with a
// provider, plus opaque references and projections.
package models

import "time"

// Membership statuses.
const (
	StatusInvited                   = "INVITED"
	StatusPendingProviderAcceptance = "PENDING_PROVIDER_ACCEPTANCE"
	StatusPendingSetup              = "PENDING_SETUP"
	StatusActive                    = "ACTIVE"
	StatusDeclined                  = "DECLINED"
	StatusExpired                   = "EXPIRED"
	StatusCancelled                 = "CANCELLED"
	StatusSuspended                 = "SUSPENDED"
	StatusEnding                    = "ENDING"
	// StatusTemporarilyUnavailable (Section 58.2) is set by the provider or
	// the company with a reason and optional end time; the membership stays
	// live and returns to ACTIVE when cleared.
	StatusTemporarilyUnavailable = "TEMPORARILY_UNAVAILABLE"
	StatusRemoved                = "REMOVED"
)

// Provider modes.
//
// A provider is INDEPENDENT by the ABSENCE of a membership row for it --
// this repository never writes ProviderModeIndependent to a stored
// Membership, since there is no membership row to write it on. Every
// Membership this package's repository creates is, by construction,
// ProviderModeOrganizationManaged. The constant exists so callers that
// need to REPORT a provider's mode (e.g. a login/session response
// discriminating an org-managed provider client from an independent one,
// see Section 30 WP19) have a single typed source of truth instead of
// duplicating the literal.
//
// There is deliberately no MIXED value: Membership.Live's doc comment
// establishes a provider occupies at most one live membership per service
// category -- a single settlement slot -- so simultaneous independent and
// organization-managed standing in the same category is not a state this
// domain represents. A provider that is INDEPENDENT in one service
// category (no membership row there) and ORGANIZATION_MANAGED in another
// (a live membership row there) reports each category's mode
// independently; it is never asked to collapse the two into one value.
const (
	ProviderModeIndependent         = "INDEPENDENT"
	ProviderModeOrganizationManaged = "ORGANIZATION_MANAGED"
)

// Service categories and their owning services.
const (
	CategoryDispatch = "DISPATCH"
	CategoryTaxi     = "TAXI"
	CategoryHauling  = "HAULING"
)

// Onboarding sources.
const (
	SourceSponsored = "ORGANIZATION_SPONSORED"
	SourceLinked    = "EXISTING_PROVIDER_LINKED"
)

// Relationship types.
const (
	RelationshipEmployee   = "EMPLOYEE"
	RelationshipContractor = "CONTRACTOR"
	RelationshipPartner    = "PARTNER"
)

// Invitation statuses.
const (
	InvitationPending   = "PENDING"
	InvitationAccepted  = "ACCEPTED"
	InvitationDeclined  = "DECLINED"
	InvitationExpired   = "EXPIRED"
	InvitationCancelled = "CANCELLED"
)

// Saga statuses.
const (
	SagaInProgress             = "IN_PROGRESS"
	SagaCompleted              = "COMPLETED"
	SagaBlocked                = "BLOCKED"
	SagaReconciliationRequired = "RECONCILIATION_REQUIRED"
	SagaFailedPermanent        = "FAILED_PERMANENT"
)

// Sub-wallet statuses.
const (
	SubWalletNotRequested           = "NOT_REQUESTED"
	SubWalletRequested              = "REQUESTED"
	SubWalletActive                 = "ACTIVE"
	SubWalletFailedRetryable        = "FAILED_RETRYABLE"
	SubWalletFailedPermanent        = "FAILED_PERMANENT"
	SubWalletReconciliationRequired = "RECONCILIATION_REQUIRED"
	SubWalletDisabled               = "DISABLED"
)

// Membership is an organization's relationship with a provider.
type Membership struct {
	ID                    string
	OrganizationID        string
	ProviderService       string
	ServiceCategory       string
	ProviderID            *string
	ProviderMode          string
	OnboardingSource      string
	RelationshipType      string
	EmploymentType        *string
	EmployeeNumber        *string
	HomeBranchID          *string
	Status                string
	AssociationAcceptedAt *time.Time
	JoinedAt              *time.Time
	SuspendedAt           *time.Time
	EndingAt              *time.Time
	RemovedAt             *time.Time
	SourceVersion         int64
	LastEventID           *string
	SyncedAt              *time.Time
	Version               int64
	CreatedAt             time.Time
	UpdatedAt             time.Time
}

// Live reports whether the membership still occupies the provider's single
// settlement slot for its service category.
func (m Membership) Live() bool {
	switch m.Status {
	case StatusPendingProviderAcceptance, StatusPendingSetup, StatusActive, StatusTemporarilyUnavailable, StatusSuspended, StatusEnding:
		return true
	default:
		return false
	}
}

// Invitation is a provider association invitation. Only the token hash is
// stored, and it never carries a password or temporary credential.
type Invitation struct {
	ID                    string
	OrganizationID        string
	MembershipID          *string
	ProviderService       string
	LegalName             string
	EmailNormalized       string
	PhoneE164             string
	ExistingProviderID    *string
	InvitationTokenHash   string
	Status                string
	ExpiresAt             time.Time
	DeliveryStatus        string
	NotificationReference *string
	Attempts              int
	CreatedBy             string
	AcceptedAt            *time.Time
	DeclinedAt            *time.Time
	ConsumedAt            *time.Time
	// LastSentAt and ResendCount are the resend rate-limit state (FLEET-10.8).
	LastSentAt  *time.Time
	ResendCount int
	Version     int64
	CreatedAt   time.Time
	UpdatedAt   time.Time
}

// Capability is an organization-controlled provider capability set.
type Capability struct {
	ID             string
	OrganizationID string
	MembershipID   string
	ServiceType    string
	VehicleClasses []string
	OperatingZones []string
	Qualifications []string
	ValidFrom      time.Time
	ValidUntil     *time.Time
	Status         string
	Version        int64
	CreatedAt      time.Time
	UpdatedAt      time.Time
}

// Policy is the organization's assignment policy for a provider.
//
// ProviderDeclineRequired is a platform invariant fixed to true: a managed
// provider always keeps the right to decline offered work. The database
// enforces it with a CHECK constraint as well.
type Policy struct {
	MembershipID            string
	OrganizationID          string
	AssignmentMode          string
	ProviderDeclineRequired bool
	VisibilityPolicy        string
	ShiftRestrictions       map[string]any
	ZoneRestrictions        map[string]any
	WorkloadRestrictions    map[string]any
	Version                 int64
	CreatedAt               time.Time
	UpdatedAt               time.Time
}

// ProvisioningSaga tracks multi-step provider provisioning. A partially
// provisioned provider is never treated as active.
type ProvisioningSaga struct {
	ID                       string
	OrganizationID           string
	MembershipID             string
	ProviderService          string
	ProviderResolutionStatus string
	ProviderIdentityStatus   string
	AssociationStatus        string
	SubWalletStatus          string
	NotificationStatus       string
	OverallStatus            string
	IdempotencyKey           string
	Attempts                 int
	LastErrorCode            *string
	NextAttemptAt            *time.Time
	Version                  int64
	CreatedAt                time.Time
	UpdatedAt                time.Time
	// AssociationID is the owning service's association (provider link) id;
	// empty until the association was created there.
	AssociationID            string
	AssociationSourceVersion int64
}

// SubWalletLink projects the provider sub-wallet identity. It never stores a
// balance: payment-wallet-service owns the ledger.
type SubWalletLink struct {
	ProviderMembershipID string
	OrganizationID       string
	WalletAccountID      *string
	Status               string
	IdempotencyKey       *string
	SourceService        string
	SourceVersion        int64
	LastEventID          *string
	SyncedAt             *time.Time
	CreatedAt            time.Time
	UpdatedAt            time.Time
}

// HistoryEntry is one append-only membership transition.
type HistoryEntry struct {
	ID             string    `json:"id"`
	OrganizationID string    `json:"organizationId"`
	MembershipID   string    `json:"membershipId"`
	FromStatus     string    `json:"fromStatus"`
	ToStatus       string    `json:"toStatus"`
	ActorType      string    `json:"actorType"`
	ActorID        string    `json:"actorId"`
	ReasonCode     string    `json:"reasonCode"`
	ReasonText     *string   `json:"reasonText"`
	RequestID      string    `json:"requestId"`
	CorrelationID  string    `json:"correlationId"`
	OccurredAt     time.Time `json:"occurredAt"`
}

// AllowedTransitions defines the managed-provider membership state machine
// (Section 58.2). INVITED / PENDING_PROVIDER_ACCEPTANCE -> EXPIRED is applied
// by the invitation-expiry worker, and ENDING -> REMOVED by the offboarding
// worker once no live work remains.
var AllowedTransitions = map[string]map[string]bool{
	StatusInvited: {
		StatusPendingProviderAcceptance: true,
		StatusDeclined:                  true,
		StatusExpired:                   true,
		StatusCancelled:                 true,
	},
	StatusPendingProviderAcceptance: {
		StatusPendingSetup: true,
		StatusDeclined:     true,
		StatusExpired:      true,
		StatusCancelled:    true,
	},
	StatusPendingSetup: {
		StatusActive:    true,
		StatusCancelled: true,
	},
	StatusActive: {
		StatusTemporarilyUnavailable: true,
		StatusSuspended:              true,
		StatusEnding:                 true,
	},
	StatusTemporarilyUnavailable: {
		StatusActive:    true,
		StatusSuspended: true,
		StatusEnding:    true,
	},
	StatusSuspended: {
		StatusActive: true,
		StatusEnding: true,
	},
	StatusEnding:    {StatusRemoved: true},
	StatusDeclined:  {},
	StatusExpired:   {},
	StatusCancelled: {},
	StatusRemoved:   {},
}

// CanTransition reports whether a membership move is allowed.
func CanTransition(from string, to string) bool {
	next, ok := AllowedTransitions[from]
	if !ok {
		return false
	}
	return next[to]
}

// BranchAssignment is one placement of a provider at a branch (spec 57.2
// provider_branch_assignments). The active primary placement is mirrored in
// Membership.HomeBranchID.
type BranchAssignment struct {
	ID             string     `json:"id"`
	OrganizationID string     `json:"organizationId"`
	MembershipID   string     `json:"membershipId"`
	BranchID       string     `json:"branchId"`
	StartsAt       time.Time  `json:"startsAt"`
	EndsAt         *time.Time `json:"endsAt,omitempty"`
	IsPrimary      bool       `json:"isPrimary"`
	CreatedBy      string     `json:"-"`
	CreatedAt      time.Time  `json:"createdAt"`
}

// MembershipRef names one membership a Section 58.2 lifecycle worker acts on.
type MembershipRef struct {
	OrganizationID, MembershipID, InvitationID string
}
