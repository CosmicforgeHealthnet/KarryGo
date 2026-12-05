package models

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

// Geography change kinds. Each targets one zone inside one market; country,
// state and market creation stay out of the admin surface (they are seed and
// governance decisions, not day-to-day pricing operations).
const (
	ChangeZoneCreate  = "ZONE_CREATE"
	ChangeZoneShape   = "ZONE_SHAPE"
	ChangeZoneStatus  = "ZONE_STATUS"
	ChangeZoneMapping = "ZONE_MAPPING"
)

// Geography change statuses, in lifecycle order.
const (
	ChangeDraft     = "DRAFT"
	ChangeSubmitted = "SUBMITTED"
	ChangeApproved  = "APPROVED"
	ChangeRejected  = "REJECTED"
	ChangeApplied   = "APPLIED"
)

// Zone statuses.
const (
	ZoneActive   = "ACTIVE"
	ZoneInactive = "INACTIVE"
)

var (
	// ErrStaleChange means the change moved on since the caller read it.
	ErrStaleChange = errors.New("geography: change version does not match")
	// ErrChangeState means the requested step is not legal from the current status.
	ErrChangeState = errors.New("geography: change is not in the required status")
	// ErrInvalidChange is a malformed change payload.
	ErrInvalidChange = errors.New("geography: invalid change")
)

// ChangePayload is the exact, closed description of what a change will do.
// Unknown fields are refused, so an approver sees everything that will apply.
type ChangePayload struct {
	ZoneID          string       `json:"zone_id,omitempty"`
	Code            string       `json:"code,omitempty"`
	Name            string       `json:"name,omitempty"`
	Shape           *CircleShape `json:"shape,omitempty"`
	Status          string       `json:"status,omitempty"`
	ConsumerService string       `json:"consumer_service,omitempty"`
	ConsumerZoneID  string       `json:"consumer_zone_id,omitempty"`
	ValidFrom       string       `json:"valid_from,omitempty"`
}

// Change is a geography change request.
type Change struct {
	ID                string          `json:"id"`
	Kind              string          `json:"kind"`
	MarketID          string          `json:"market_id"`
	ZoneID            string          `json:"zone_id,omitempty"`
	Payload           json.RawMessage `json:"payload"`
	PayloadHash       string          `json:"payload_hash"`
	Status            string          `json:"status"`
	Version           int64           `json:"version"`
	CreatedBy         string          `json:"created_by"`
	Reason            string          `json:"reason"`
	ApprovalRequestID string          `json:"approval_request_id,omitempty"`
	ResultRef         string          `json:"result_ref,omitempty"`
	AppliedBy         string          `json:"applied_by,omitempty"`
	AppliedAt         *time.Time      `json:"applied_at,omitempty"`
	CreatedAt         time.Time       `json:"created_at"`
	UpdatedAt         time.Time       `json:"updated_at"`
}

// ChangeEvent is one step of a change's lifecycle.
type ChangeEvent struct {
	Action       string    `json:"action"`
	FromStatus   string    `json:"from_status"`
	ToStatus     string    `json:"to_status"`
	PerformedBy  string    `json:"performed_by"`
	Reason       string    `json:"reason"`
	HQApprovalID string    `json:"hq_approval_id,omitempty"`
	OccurredAt   time.Time `json:"occurred_at"`
}

// DecodeChangePayload strictly decodes and validates a payload for kind and
// returns it normalized (trimmed), ready to be hashed canonically.
func DecodeChangePayload(kind string, raw json.RawMessage, now time.Time) (ChangePayload, error) {
	var payload ChangePayload
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&payload); err != nil {
		return ChangePayload{}, fmt.Errorf("%w: %v", ErrInvalidChange, err)
	}
	if decoder.More() {
		return ChangePayload{}, fmt.Errorf("%w: trailing data", ErrInvalidChange)
	}
	payload.ZoneID = strings.TrimSpace(payload.ZoneID)
	payload.Code = strings.TrimSpace(payload.Code)
	payload.Name = strings.TrimSpace(payload.Name)
	payload.Status = strings.TrimSpace(payload.Status)
	payload.ConsumerService = strings.TrimSpace(payload.ConsumerService)
	payload.ConsumerZoneID = strings.TrimSpace(payload.ConsumerZoneID)
	payload.ValidFrom = strings.TrimSpace(payload.ValidFrom)

	var problems []string
	bounded := func(name, value string, required bool) {
		if value == "" {
			if required {
				problems = append(problems, name+" is required")
			}
			return
		}
		if len(value) > 128 {
			problems = append(problems, name+" is longer than 128 characters")
		}
	}
	none := func(name string, present bool) {
		if present {
			problems = append(problems, name+" does not apply to "+kind)
		}
	}
	switch kind {
	case ChangeZoneCreate:
		bounded("code", payload.Code, true)
		bounded("name", payload.Name, true)
		none("zone_id", payload.ZoneID != "")
		none("status", payload.Status != "")
		none("consumer_service", payload.ConsumerService != "" || payload.ConsumerZoneID != "" || payload.ValidFrom != "")
		if payload.Shape == nil {
			problems = append(problems, "shape is required")
		}
	case ChangeZoneShape:
		bounded("zone_id", payload.ZoneID, true)
		none("code", payload.Code != "" || payload.Name != "")
		none("status", payload.Status != "")
		none("consumer_service", payload.ConsumerService != "" || payload.ConsumerZoneID != "" || payload.ValidFrom != "")
		if payload.Shape == nil {
			problems = append(problems, "shape is required")
		}
	case ChangeZoneStatus:
		bounded("zone_id", payload.ZoneID, true)
		none("code", payload.Code != "" || payload.Name != "")
		none("shape", payload.Shape != nil)
		none("consumer_service", payload.ConsumerService != "" || payload.ConsumerZoneID != "" || payload.ValidFrom != "")
		if payload.Status != ZoneActive && payload.Status != ZoneInactive {
			problems = append(problems, "status must be ACTIVE or INACTIVE")
		}
	case ChangeZoneMapping:
		bounded("zone_id", payload.ZoneID, true)
		bounded("consumer_service", payload.ConsumerService, true)
		bounded("consumer_zone_id", payload.ConsumerZoneID, true)
		none("code", payload.Code != "" || payload.Name != "")
		none("shape", payload.Shape != nil)
		none("status", payload.Status != "")
		if payload.ValidFrom == "" {
			problems = append(problems, "valid_from is required")
		} else if at, err := time.Parse(time.RFC3339, payload.ValidFrom); err != nil {
			problems = append(problems, "valid_from must be RFC 3339")
		} else {
			// Back-dating would silently restate quotes already issued.
			if at.Before(now.Add(-time.Minute)) {
				problems = append(problems, "valid_from cannot be in the past")
			}
			payload.ValidFrom = at.UTC().Format(time.RFC3339)
		}
	default:
		return ChangePayload{}, fmt.Errorf("%w: kind %q is not a geography change", ErrInvalidChange, kind)
	}
	if payload.Shape != nil {
		if err := payload.Shape.Validate(); err != nil {
			problems = append(problems, err.Error())
		}
	}
	if len(problems) > 0 {
		return ChangePayload{}, fmt.Errorf("%w: %s", ErrInvalidChange, strings.Join(problems, "; "))
	}
	return payload, nil
}
