// Package fleetevents is the receiving side of the Fleet Section 61 event
// contract (docs/implementation/fleet-sections-34-72/EVENT-CONSUMER-CONTRACT.md).
//
// fleet-partner-service delivers each event from its transactional outbox to
// every subscribed service as one HMAC-signed POST to
// /internal/fleet-events/v1/events at the root of the receiving service. This
// package gives every receiver the same envelope type, the same validation,
// the same inbox dedupe and the same response semantics, so the services only
// write the part that is genuinely theirs: what an event means to them.
//
// Delivery is at-least-once. The inbox makes a redelivered eventId a no-op,
// but a processor must still be idempotent on its own business key, because
// two concurrent first deliveries of one event can both reach it.
package fleetevents

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"strings"
	"time"
)

// IngestPath is where every receiver mounts the route, at its ROOT (not under
// its /api/v1 base). Fleet appends it to a bare-origin consumer URL.
const IngestPath = "/internal/fleet-events/v1/events"

// Producer is the only service allowed to deliver on this route.
const Producer = "fleet-partner-service"

// MaxBodyBytes bounds one delivered event. A legitimate event is a few
// kilobytes; an unbounded read on an authenticated route is still a way to
// exhaust memory.
const MaxBodyBytes = 256 << 10

// Aggregate identifies the entity whose state changed.
type Aggregate struct {
	Type    string `json:"type"`
	ID      string `json:"id"`
	Version int64  `json:"version"`
}

// Actor is who caused the change.
type Actor struct {
	Type string `json:"type"`
	ID   string `json:"id,omitempty"`
}

// Metadata carries handling hints. Backfill events must be applied but must
// not re-trigger customer-facing side effects.
type Metadata struct {
	Classification string `json:"classification"`
	RetentionClass string `json:"retentionClass"`
	Backfill       bool   `json:"backfill"`
}

// Envelope is the Section 61 wire form. Unknown fields are ignored on decode,
// which is the contract's forward-compatibility rule.
type Envelope struct {
	EventID        string          `json:"eventId"`
	EventType      string          `json:"eventType"`
	SchemaVersion  int             `json:"schemaVersion"`
	OccurredAt     time.Time       `json:"occurredAt"`
	Producer       string          `json:"producer"`
	Aggregate      Aggregate       `json:"aggregate"`
	OrganizationID string          `json:"organizationId,omitempty"`
	Actor          Actor           `json:"actor"`
	RequestID      string          `json:"requestId,omitempty"`
	CorrelationID  string          `json:"correlationId"`
	CausationID    string          `json:"causationId,omitempty"`
	Traceparent    string          `json:"traceparent,omitempty"`
	Data           json.RawMessage `json:"data"`
	Metadata       Metadata        `json:"metadata"`
}

// ErrInvalidEnvelope is a structural rejection (permanent, 400).
var ErrInvalidEnvelope = errors.New("fleetevents: invalid envelope")

// Decode parses and validates one delivered body.
func Decode(body []byte) (Envelope, error) {
	var env Envelope
	if err := json.Unmarshal(body, &env); err != nil {
		return Envelope{}, ErrInvalidEnvelope
	}
	if err := env.Validate(); err != nil {
		return Envelope{}, err
	}
	return env, nil
}

// Validate checks the required fields of the contract.
func (e Envelope) Validate() error {
	switch {
	case strings.TrimSpace(e.EventID) == "",
		strings.TrimSpace(e.EventType) == "",
		e.SchemaVersion < 1,
		e.OccurredAt.IsZero(),
		e.Producer != Producer,
		strings.TrimSpace(e.Aggregate.Type) == "",
		strings.TrimSpace(e.Aggregate.ID) == "",
		e.Aggregate.Version < 1:
		return ErrInvalidEnvelope
	}
	if len(e.Data) > 0 {
		var probe map[string]json.RawMessage
		if err := json.Unmarshal(e.Data, &probe); err != nil {
			return ErrInvalidEnvelope
		}
	}
	return nil
}

// Name is the event type without a trailing ".v1". The frozen contract sends
// names without the suffix; tolerating it keeps a receiver correct during the
// ADR-005 rename and against a manual replay of an older outbox row.
func (e Envelope) Name() string {
	return NormalizeType(e.EventType)
}

// NormalizeType strips a ".vN" version suffix.
func NormalizeType(eventType string) string {
	t := strings.TrimSpace(eventType)
	if i := strings.LastIndex(t, ".v"); i > 0 {
		suffix := t[i+2:]
		if suffix != "" && strings.Trim(suffix, "0123456789") == "" {
			return t[:i]
		}
	}
	return t
}

// DataString reads the first non-empty string among keys in data.
func (e Envelope) DataString(keys ...string) string {
	if len(e.Data) == 0 {
		return ""
	}
	var data map[string]any
	if err := json.Unmarshal(e.Data, &data); err != nil {
		return ""
	}
	for _, key := range keys {
		if value, ok := data[key].(string); ok && strings.TrimSpace(value) != "" {
			return strings.TrimSpace(value)
		}
	}
	return ""
}

// Hash is a stable fingerprint of the delivered body, used to tell a genuine
// redelivery from a different event reusing an eventId.
func Hash(body []byte) string {
	sum := sha256.Sum256(body)
	return hex.EncodeToString(sum[:])
}
