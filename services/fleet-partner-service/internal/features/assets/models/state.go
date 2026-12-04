package models

import "time"

// Asset operational statuses (Section 58.7). The asset keeps two columns:
// operational_status (what it may do now) and lifecycle_status (ACTIVE,
// RETIRED, ARCHIVED). The spec's single state names map onto them as
// documented in ADR-007 (W2):
//
//	available            -> AVAILABLE
//	reserved             -> RESERVED
//	assigned             -> ASSIGNED
//	in_operation         -> IN_USE
//	inspection_due       -> INSPECTION_DUE
//	maintenance_hold     -> UNDER_MAINTENANCE | OUT_OF_SERVICE
//	restricted           -> BLOCKED (safety block)
//	retired              -> lifecycle RETIRED
//	draft                -> DRAFT (X1, ADR-017)
//	pending_verification -> PENDING_VERIFICATION (X1, ADR-017)
const (
	// OpDraft and OpPendingVerification (Section 58.7, X1): an asset
	// registered but not yet verified. Neither ever enters operation.
	OpDraft               = "DRAFT"
	OpPendingVerification = "PENDING_VERIFICATION"

	OpAvailable        = "AVAILABLE"
	OpReserved         = "RESERVED"
	OpAssigned         = "ASSIGNED"
	OpInUse            = "IN_USE"
	OpInspectionDue    = "INSPECTION_DUE"
	OpBlocked          = "BLOCKED"
	OpUnderMaintenance = "UNDER_MAINTENANCE"
	OpOutOfService     = "OUT_OF_SERVICE"

	LifecycleActive   = "ACTIVE"
	LifecycleRetired  = "RETIRED"
	LifecycleArchived = "ARCHIVED"
)

// operationalTransitions is the Section 58.7 operational matrix. The same
// matrix is enforced by the fleet_partner_asset_status_guard trigger
// (migrations 000108 and 000142), so a raw UPDATE cannot skip it. A safety block can be
// replaced only by the authorized return to service (BLOCKED -> AVAILABLE |
// ASSIGNED) or a deeper hold (UNDER_MAINTENANCE).
var operationalTransitions = map[string]map[string]bool{
	// X1: submit, then verify or send back for remediation.
	OpDraft:               {OpPendingVerification: true},
	OpPendingVerification: {OpAvailable: true, OpDraft: true},
	OpAvailable:           {OpReserved: true, OpAssigned: true, OpInUse: true, OpInspectionDue: true, OpBlocked: true, OpUnderMaintenance: true, OpOutOfService: true},
	OpReserved:            {OpAvailable: true, OpAssigned: true, OpInspectionDue: true, OpBlocked: true, OpUnderMaintenance: true, OpOutOfService: true},
	OpAssigned:            {OpAvailable: true, OpInUse: true, OpInspectionDue: true, OpBlocked: true, OpUnderMaintenance: true, OpOutOfService: true},
	OpInUse:               {OpAvailable: true, OpAssigned: true, OpInspectionDue: true, OpBlocked: true, OpOutOfService: true},
	OpInspectionDue:       {OpAvailable: true, OpAssigned: true, OpBlocked: true, OpUnderMaintenance: true, OpOutOfService: true},
	OpBlocked:             {OpAvailable: true, OpAssigned: true, OpUnderMaintenance: true},
	OpUnderMaintenance:    {OpAvailable: true, OpAssigned: true, OpBlocked: true, OpOutOfService: true},
	OpOutOfService:        {OpAvailable: true, OpAssigned: true, OpBlocked: true, OpUnderMaintenance: true},
}

// OperationalStatuses lists every operational status in matrix order.
func OperationalStatuses() []string {
	return []string{OpDraft, OpPendingVerification, OpAvailable, OpReserved, OpAssigned, OpInUse, OpInspectionDue, OpBlocked, OpUnderMaintenance, OpOutOfService}
}

// CanTransitionOperational reports whether an operational move is allowed.
func CanTransitionOperational(from, to string) bool {
	return from != to && operationalTransitions[from][to]
}

// CanTransitionLifecycle reports whether a lifecycle move is allowed:
// ACTIVE -> RETIRED | ARCHIVED and RETIRED -> ARCHIVED.
func CanTransitionLifecycle(from, to string) bool {
	switch from {
	case LifecycleActive:
		return to == LifecycleRetired || to == LifecycleArchived
	case LifecycleRetired:
		return to == LifecycleArchived
	}
	return false
}

// SpecState is the Section 58.7 state name for an asset's two columns.
func SpecState(operational, lifecycle string) string {
	if lifecycle == LifecycleRetired || lifecycle == LifecycleArchived {
		return "retired"
	}
	switch operational {
	case OpDraft:
		return "draft"
	case OpPendingVerification:
		return "pending_verification"
	case OpAvailable:
		return "available"
	case OpReserved:
		return "reserved"
	case OpAssigned:
		return "assigned"
	case OpInUse:
		return "in_operation"
	case OpInspectionDue:
		return "inspection_due"
	case OpUnderMaintenance, OpOutOfService:
		return "maintenance_hold"
	case OpBlocked:
		return "restricted"
	}
	return "unknown"
}

// Unverified reports whether an asset has not yet passed verification
// (DRAFT or PENDING_VERIFICATION) and so may not be reserved, assigned,
// blocked into operation or used.
func Unverified(operational string) bool {
	return operational == OpDraft || operational == OpPendingVerification
}

// VerificationInput is the body of the asset verification commands.
type VerificationInput struct {
	ExpectedVersion int64  `json:"expectedVersion"`
	Reason          string `json:"reason"`
}

// Reservation statuses.
const (
	ReservationScheduled = "SCHEDULED"
	ReservationActive    = "ACTIVE"
	ReservationConsumed  = "CONSUMED"
	ReservationExpired   = "EXPIRED"
	ReservationReleased  = "RELEASED"
)

// MaxReservationWindow bounds one reservation.
const MaxReservationWindow = 30 * 24 * time.Hour

// Reservation holds an asset for one purpose over a bounded window.
type Reservation struct {
	ID             string    `json:"id"`
	OrganizationID string    `json:"organizationId"`
	AssetID        string    `json:"assetId"`
	ReservedFrom   time.Time `json:"from"`
	ReservedTo     time.Time `json:"to"`
	Purpose        string    `json:"purpose"`
	Status         string    `json:"status"`
	CreatedBy      string    `json:"createdBy"`
	Version        int64     `json:"version"`
	CreatedAt      time.Time `json:"createdAt"`
	UpdatedAt      time.Time `json:"updatedAt"`
}

// ReserveInput is POST /assets/{id}/reserve.
type ReserveInput struct {
	From    time.Time `json:"from"`
	To      time.Time `json:"to"`
	Purpose string    `json:"purpose"`
}

// RetireResult is the retire command's outcome: either the retired asset or
// the approval request that must be decided first.
type RetireResult struct {
	Asset
	ApprovalRequestID string `json:"approvalRequestId,omitempty"`
	ApprovalStatus    string `json:"approvalStatus,omitempty"`
}
