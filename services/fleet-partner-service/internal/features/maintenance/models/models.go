// Package models holds the Section 18 maintenance domain: preventive
// maintenance schedules, work orders and their pure rules (when a schedule is
// due, which work-order transitions are allowed).
package models

import (
	"encoding/json"
	"time"

	assetmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
)

type Schedule struct {
	ID              string     `json:"id"`
	OrganizationID  string     `json:"organizationId"`
	AssetID         string     `json:"assetId"`
	TriggerType     string     `json:"triggerType"`
	Status          string     `json:"status"`
	IntervalValue   *float64   `json:"intervalValue"`
	NextDueOdometer *float64   `json:"nextDueOdometer"`
	NextDueHours    *float64   `json:"nextDueHours"`
	NextDueDate     *time.Time `json:"nextDueDate"`
	Critical        bool       `json:"critical"`
	Version         int64      `json:"version"`
	CreatedAt       time.Time  `json:"createdAt"`
	UpdatedAt       time.Time  `json:"updatedAt"`
}
type WorkOrder struct {
	ID                    string          `json:"id"`
	OrganizationID        string          `json:"organizationId"`
	AssetID               string          `json:"assetId"`
	SourceType            string          `json:"sourceType"`
	SourceReference       string          `json:"sourceReference"`
	Priority              string          `json:"priority"`
	Diagnosis             string          `json:"diagnosis"`
	RequiredWork          string          `json:"requiredWork"`
	Status                string          `json:"status"`
	ApprovedBy            string          `json:"approvedBy"`
	ReturnToServiceStatus string          `json:"returnToServiceStatus"`
	ApprovedAt            *time.Time      `json:"approvedAt"`
	StartedAt             *time.Time      `json:"startedAt"`
	CompletedAt           *time.Time      `json:"completedAt"`
	DowntimeStart         *time.Time      `json:"downtimeStart"`
	DowntimeEnd           *time.Time      `json:"downtimeEnd"`
	EvidenceMediaIDs      json.RawMessage `json:"evidenceMediaIds"`
	EstimatedCostMinor    *int64          `json:"estimatedCostMinor"`
	CostCurrency          *string         `json:"costCurrency"`
	RequestedBy           string          `json:"requestedBy"`
	SubmittedBy           string          `json:"submittedBy"`
	ApprovalRequestID     string          `json:"approvalRequestId"`
	Version               int64           `json:"version"`
	CreatedAt             time.Time       `json:"createdAt"`
	UpdatedAt             time.Time       `json:"updatedAt"`
}

type WorkAction struct {
	ExpectedVersion  int64    `json:"expectedVersion"`
	Diagnosis        string   `json:"diagnosis"`
	RequiredWork     string   `json:"requiredWork"`
	Reason           string   `json:"reason"`
	Status           string   `json:"status"`
	EvidenceMediaIDs []string `json:"evidenceMediaIds"`
	// ApprovalRequestID is the approved WORK_ORDER_APPROVAL request a
	// work order at or above the cost threshold needs (Section 58.8).
	ApprovalRequestID string `json:"approvalRequestId"`
}

// Page selects one keyset page of schedules.
type Page struct {
	Limit   int
	After   *time.Time
	AfterID string
}

// DueSchedule is an active schedule that has come due.
type DueSchedule struct {
	ID, AssetID string
	Critical    bool
}

// ManualTransitions are the work-order status changes a plain update may
// make (Section 58.8). Approval, completion and return to service are their
// own commands (see WorkOrderCommandAllowed).
//
//	DRAFT -> PENDING_APPROVAL (submitted) | CANCELLED
//	PENDING_APPROVAL -> APPROVED (approve) | CANCELLED
//	APPROVED -> SCHEDULED | IN_PROGRESS | COMPLETED (complete) | CANCELLED
//	SCHEDULED -> IN_PROGRESS | CANCELLED
//	IN_PROGRESS -> WAITING_PARTS | QUALITY_CHECK | COMPLETED (complete) | CANCELLED
//	WAITING_PARTS -> IN_PROGRESS | CANCELLED
//	QUALITY_CHECK -> IN_PROGRESS (rework) | COMPLETED (complete)
//	COMPLETED -> RETURNED_TO_SERVICE (return to service)
var ManualTransitions = map[string]map[string]bool{
	"DRAFT":            {"PENDING_APPROVAL": true, "CANCELLED": true},
	"PENDING_APPROVAL": {"CANCELLED": true},
	"APPROVED":         {"SCHEDULED": true, "IN_PROGRESS": true, "CANCELLED": true},
	"SCHEDULED":        {"IN_PROGRESS": true, "CANCELLED": true},
	"IN_PROGRESS":      {"WAITING_PARTS": true, "QUALITY_CHECK": true, "CANCELLED": true},
	"WAITING_PARTS":    {"IN_PROGRESS": true, "CANCELLED": true},
	"QUALITY_CHECK":    {"IN_PROGRESS": true},
}

// WorkOrderCommandAllowed reports whether a named command may run from status.
func WorkOrderCommandAllowed(command, status string) bool {
	switch command {
	case "APPROVE":
		return status == "PENDING_APPROVAL"
	case "COMPLETE":
		return status == "APPROVED" || status == "IN_PROGRESS" || status == "QUALITY_CHECK"
	case "RETURN_TO_SERVICE":
		return status == "COMPLETED"
	}
	return false
}

// WorkOrderNeedsThresholdApproval reports whether a costed work order needs
// an approved WORK_ORDER_APPROVAL request: its estimate is at or above the
// threshold (minor units).
func WorkOrderNeedsThresholdApproval(estimate *int64, threshold int64) bool {
	return estimate != nil && *estimate >= threshold
}

// ScheduleDue reports whether a schedule is due for the asset at now.
func ScheduleDue(v Schedule, a assetmodels.Asset, now time.Time) bool {
	switch v.TriggerType {
	case "DATE":
		return v.NextDueDate != nil && !v.NextDueDate.After(now)
	case "MILEAGE":
		return v.NextDueOdometer != nil && a.Odometer >= *v.NextDueOdometer
	case "OPERATING_HOURS":
		return v.NextDueHours != nil && a.OperatingHours >= *v.NextDueHours
	case "COMBINED":
		return (v.NextDueDate != nil && !v.NextDueDate.After(now)) || (v.NextDueOdometer != nil && a.Odometer >= *v.NextDueOdometer) || (v.NextDueHours != nil && a.OperatingHours >= *v.NextDueHours)
	}
	return false
}

// WorkOrderTask is one checklist step of a work order (spec 57.5
// work_order_tasks).
type WorkOrderTask struct {
	ID             string     `json:"id"`
	OrganizationID string     `json:"organizationId"`
	WorkOrderID    string     `json:"workOrderId"`
	SequenceNo     int        `json:"sequenceNo"`
	Description    string     `json:"description"`
	Status         string     `json:"status"`
	LabourMinutes  int        `json:"labourMinutes"`
	ResultNote     string     `json:"resultNote"`
	CompletedBy    string     `json:"completedBy,omitempty"`
	CompletedAt    *time.Time `json:"completedAt,omitempty"`
	CreatedAt      time.Time  `json:"createdAt"`
}

// TaskInput adds a task or records its result. Status on completion is
// DONE (default) or SKIPPED, which needs a result note.
type TaskInput struct {
	Description   string `json:"description"`
	LabourMinutes int    `json:"labourMinutes"`
	ResultNote    string `json:"resultNote"`
	Status        string `json:"status"`
}
