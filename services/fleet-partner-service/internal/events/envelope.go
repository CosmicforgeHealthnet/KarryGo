// Package events implements the transactional outbox, the consumer inbox and
// the corporate event envelope.
//
// Every organization-owned corporate event carries organizationId,
// correlationId, aggregate identity/version, a globally unique event ID, a
// versioned event type and producer. Platform-scoped events (no organization)
// must be explicitly documented in docs/events-and-jobs.md.
//
// Two JSON shapes exist (ADR-005, Section 61):
//
//   - the STORED shape (Envelope's own JSON): flat aggregateType/aggregateId/
//     aggregateVersion and "payload", plus the Section 61 context fields
//     (actor, requestId, causationId, traceparent, metadata). Every reader
//     inside Fleet (automation, webhooks, analytics, tests) keeps working on
//     it unchanged.
//   - the WIRE shape (WireEnvelope, Section 61): nested aggregate{type,id,
//     version}, "data", and the Section 61 event name without the ".v1"
//     suffix. This is what signed HTTP delivery and the Redis stream carry.
//
// Envelope.UnmarshalJSON accepts both shapes, so consumers inside Fleet
// understand events from producers that have and have not migrated yet.
package events

import (
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/config"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// EnvelopeActor identifies who caused an event (Section 61).
type EnvelopeActor struct {
	Type string `json:"type"`
	ID   string `json:"id,omitempty"`
}

// EnvelopeMetadata carries the Section 61 data-handling metadata.
type EnvelopeMetadata struct {
	Classification string `json:"classification"`
	RetentionClass string `json:"retentionClass"`
	Backfill       bool   `json:"backfill"`
}

// Envelope is the wire header of every corporate event.
type Envelope struct {
	EventID          string           `json:"eventId"`
	EventType        string           `json:"eventType"`
	SchemaVersion    int              `json:"schemaVersion"`
	AggregateType    string           `json:"aggregateType"`
	AggregateID      string           `json:"aggregateId"`
	AggregateVersion int64            `json:"aggregateVersion"`
	OrganizationID   string           `json:"organizationId,omitempty"`
	CorrelationID    string           `json:"correlationId"`
	OccurredAt       time.Time        `json:"occurredAt"`
	Producer         string           `json:"producer"`
	Payload          json.RawMessage  `json:"payload"`
	Actor            EnvelopeActor    `json:"actor"`
	RequestID        string           `json:"requestId,omitempty"`
	CausationID      string           `json:"causationId,omitempty"`
	Traceparent      string           `json:"traceparent,omitempty"`
	Metadata         EnvelopeMetadata `json:"metadata"`
}

// WireAggregate is the nested Section 61 aggregate identity.
type WireAggregate struct {
	Type    string `json:"type"`
	ID      string `json:"id"`
	Version int64  `json:"version"`
}

// WireEnvelope is the Section 61 envelope delivered to other services.
type WireEnvelope struct {
	EventID        string           `json:"eventId"`
	EventType      string           `json:"eventType"`
	SchemaVersion  int              `json:"schemaVersion"`
	OccurredAt     time.Time        `json:"occurredAt"`
	Producer       string           `json:"producer"`
	Aggregate      WireAggregate    `json:"aggregate"`
	OrganizationID string           `json:"organizationId,omitempty"`
	Actor          EnvelopeActor    `json:"actor"`
	RequestID      string           `json:"requestId,omitempty"`
	CorrelationID  string           `json:"correlationId"`
	CausationID    string           `json:"causationId,omitempty"`
	Traceparent    string           `json:"traceparent,omitempty"`
	Data           json.RawMessage  `json:"data"`
	Metadata       EnvelopeMetadata `json:"metadata"`
}

// Wire converts a stored envelope into the Section 61 wire envelope: the
// event is renamed to its Section 61 name and defaults are filled for
// fields older stored rows never carried.
func (e Envelope) Wire() WireEnvelope {
	data := e.Payload
	if len(data) == 0 || string(data) == "null" {
		data = json.RawMessage(`{}`)
	}
	actor := e.Actor
	if actor.Type == "" {
		actor.Type = "system"
	}
	metadata := e.Metadata
	if metadata.Classification == "" || metadata.RetentionClass == "" {
		defaults := DefaultMetadata(e.EventType)
		if metadata.Classification == "" {
			metadata.Classification = defaults.Classification
		}
		if metadata.RetentionClass == "" {
			metadata.RetentionClass = defaults.RetentionClass
		}
	}
	schemaVersion := e.SchemaVersion
	if schemaVersion < 1 {
		schemaVersion = 1
	}
	return WireEnvelope{
		EventID: e.EventID, EventType: Section61NameFor(e.EventType, e.Payload), SchemaVersion: schemaVersion,
		OccurredAt: e.OccurredAt.UTC(), Producer: e.Producer,
		Aggregate:      WireAggregate{Type: e.AggregateType, ID: e.AggregateID, Version: e.AggregateVersion},
		OrganizationID: e.OrganizationID, Actor: actor, RequestID: e.RequestID,
		CorrelationID: e.CorrelationID, CausationID: e.CausationID, Traceparent: e.Traceparent,
		Data: data, Metadata: metadata,
	}
}

// UnmarshalJSON accepts both the stored (flat, "payload") and the Section 61
// wire (nested "aggregate", "data") shapes. A wire event whose name carries
// no version suffix is mapped back onto the registered ".vN" name when the
// registry knows it, so existing consumers keep routing on registered names.
func (e *Envelope) UnmarshalJSON(raw []byte) error {
	type stored Envelope
	var flat stored
	if err := json.Unmarshal(raw, &flat); err != nil {
		return err
	}
	var wire struct {
		Aggregate *WireAggregate  `json:"aggregate"`
		Data      json.RawMessage `json:"data"`
	}
	if err := json.Unmarshal(raw, &wire); err != nil {
		return err
	}
	*e = Envelope(flat)
	isWire := false
	if wire.Aggregate != nil {
		isWire = true
		if e.AggregateType == "" {
			e.AggregateType = wire.Aggregate.Type
		}
		if e.AggregateID == "" {
			e.AggregateID = wire.Aggregate.ID
		}
		if e.AggregateVersion == 0 {
			e.AggregateVersion = wire.Aggregate.Version
		}
	}
	if len(wire.Data) > 0 && len(e.Payload) == 0 {
		isWire = true
		e.Payload = wire.Data
	}
	if isWire && !hasVersionSuffix(e.EventType) {
		version := e.SchemaVersion
		if version < 1 {
			version = 1
		}
		candidate := fmt.Sprintf("%s.v%d", e.EventType, version)
		if _, ok := Lookup(candidate); ok {
			e.EventType = candidate
		}
	}
	return nil
}

func hasVersionSuffix(eventType string) bool {
	idx := strings.LastIndex(eventType, ".v")
	if idx < 0 || idx+2 >= len(eventType) {
		return false
	}
	for _, r := range eventType[idx+2:] {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}

// NewEnvelope builds a validated corporate event envelope.
// platformScoped must be true for the documented platform-scoped events;
// otherwise an organization ID is mandatory.
func NewEnvelope(eventType string, schemaVersion int, aggregateType string, aggregateID string, aggregateVersion int64, organizationID string, correlationID string, payload any, platformScoped bool) (Envelope, error) {
	if eventType == "" || aggregateType == "" || aggregateID == "" {
		return Envelope{}, fmt.Errorf("events: event type and aggregate identity are required")
	}
	if schemaVersion < 1 {
		return Envelope{}, fmt.Errorf("events: schema version must be positive")
	}
	if organizationID == "" && !platformScoped {
		return Envelope{}, fmt.Errorf("events: organization id is required for organization-owned events")
	}
	raw, err := json.Marshal(payload)
	if err != nil {
		return Envelope{}, fmt.Errorf("events: marshal payload: %w", err)
	}
	return Envelope{
		EventID:          ids.New(ids.PrefixEvent),
		EventType:        eventType,
		SchemaVersion:    schemaVersion,
		AggregateType:    aggregateType,
		AggregateID:      aggregateID,
		AggregateVersion: aggregateVersion,
		OrganizationID:   organizationID,
		CorrelationID:    correlationID,
		OccurredAt:       time.Now().UTC(),
		Producer:         config.ServiceName,
		Payload:          raw,
		Actor:            EnvelopeActor{Type: "system"},
		Metadata:         DefaultMetadata(eventType),
	}, nil
}
