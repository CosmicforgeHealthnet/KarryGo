package fleetevents

// Producing side of Fleet's platform-events ingest (Fleet gap 60-2).
//
// The provider services (dispatch, taxi, hauling) and
// verification-compliance-service own a provider's online state and the
// provider/vehicle verification decisions. Fleet keeps a projection of them
// for the organizations those providers work for, fed by
//
//	POST /internal/fleet-partner/v1/platform-events
//
// at the root of fleet-partner-service, signed with shared/go/serviceauth,
// one Section 61 envelope per request (the same envelope Fleet itself sends;
// see docs/implementation/fleet-sections-34-72/EVENT-CONSUMER-CONTRACT.md).
//
// PlatformOutbox is the one producer implementation every service uses:
//
//   - Emit runs in the caller's transaction. It assigns the next source
//     version for (organization, event type, subject) from a service-owned
//     counter table and appends the envelope to a service-owned outbox table
//     in shared/go/outbox shape, so "state changed" and "event recorded"
//     commit together.
//   - The counter row also remembers the last emitted state, so re-reporting
//     the same state (a heartbeat that re-marks a provider online, a trip that
//     moves a provider between two "online" sub-states) emits nothing. Fleet
//     opens a reconciliation case on a version gap, so versions must be
//     contiguous per subject, which a counter in the same transaction gives.
//   - Relay builds the existing shared/go/outbox signed HTTP relay.
//
// Producers emit only for organizations they know the provider belongs to.
// A producer that cannot know (verification-compliance-service) emits with an
// empty organization and Fleet resolves the organization from its own
// memberships; Fleet accepts and ignores events for subjects it does not
// manage, so an unknown provider never loops.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/outbox"
)

// PlatformEventsPath is Fleet's ingest route, mounted at its root.
const PlatformEventsPath = "/internal/fleet-partner/v1/platform-events"

// Platform event types (Section 61 names, no ".v1" suffix on the wire).
const (
	EventProviderAvailabilityChanged = "provider.availability.changed"
	EventProviderVerificationChanged = "provider.verification.changed"
	EventVehicleVerificationChanged  = "vehicle.verification.changed"
)

// Aggregate types Fleet's registry expects for the platform events.
const (
	AggregateProvider = "provider"
	AggregateVehicle  = "vehicle"
)

// Normalized availability states. A provider service maps its own richer
// state machine onto these three; sub-states of "online" (offered, on a
// trip) are all ONLINE, so trip progress does not produce availability
// events.
const (
	AvailabilityOnline      = "ONLINE"
	AvailabilityOffline     = "OFFLINE"
	AvailabilityUnavailable = "UNAVAILABLE"
)

// Normalized verification states.
const (
	VerificationPending   = "PENDING"
	VerificationVerified  = "VERIFIED"
	VerificationRejected  = "REJECTED"
	VerificationSuspended = "SUSPENDED"
	VerificationExpired   = "EXPIRED"
)

// PlatformEventData is the event payload. Field names are the ones Fleet's
// typed contract payload accepts (it rejects unknown fields).
type PlatformEventData struct {
	SubjectReference  string `json:"subjectReference"`
	SourceVersion     int64  `json:"sourceVersion"`
	Status            string `json:"status,omitempty"`
	ReasonCode        string `json:"reasonCode,omitempty"`
	ProviderID        string `json:"providerId,omitempty"`
	VehicleID         string `json:"vehicleId,omitempty"`
	AvailabilityState string `json:"availabilityState,omitempty"`
	VerificationState string `json:"verificationState,omitempty"`
	OwnerService      string `json:"ownerService,omitempty"`
}

// PlatformEvent is one state change to report.
type PlatformEvent struct {
	EventType      string
	AggregateType  string
	OrganizationID string
	// SubjectReference is the platform provider id (provider events) or
	// platform vehicle id (vehicle events).
	SubjectReference string
	// State is the normalized state; it also decides de-duplication.
	State         string
	ReasonCode    string
	ProviderID    string
	VehicleID     string
	OwnerService  string
	ActorType     string
	ActorID       string
	CorrelationID string
	OccurredAt    time.Time
}

// PlatformOutbox appends platform events for one producer.
type PlatformOutbox struct {
	producer     string
	outboxTable  string
	versionTable string
	now          func() time.Time
}

// NewPlatformOutbox binds a producer to its two tables. The outbox table
// has the shared/go/outbox shape; the version table has this shape:
//
//	CREATE TABLE <table> (
//	    organization_id   text NOT NULL,
//	    event_type        text NOT NULL,
//	    subject_reference text NOT NULL,
//	    source_version    bigint NOT NULL CHECK (source_version > 0),
//	    last_state        text NOT NULL DEFAULT '',
//	    updated_at        timestamptz NOT NULL DEFAULT now(),
//	    PRIMARY KEY (organization_id, event_type, subject_reference)
//	);
func NewPlatformOutbox(producer, outboxTable, versionTable string) (*PlatformOutbox, error) {
	if strings.TrimSpace(producer) == "" {
		return nil, errors.New("fleetevents: producer is required")
	}
	for _, table := range []string{outboxTable, versionTable} {
		if !tablePattern.MatchString(table) {
			return nil, fmt.Errorf("fleetevents: invalid table name %q", table)
		}
	}
	return &PlatformOutbox{producer: producer, outboxTable: outboxTable, versionTable: versionTable,
		now: func() time.Time { return time.Now().UTC() }}, nil
}

// Producer reports the bound producer name.
func (p *PlatformOutbox) Producer() string { return p.producer }

// OutboxTable reports the bound outbox table.
func (p *PlatformOutbox) OutboxTable() string { return p.outboxTable }

// Emit records one event in the caller's transaction. It returns
// emitted=false when the subject is already in this state for the
// organization (nothing is written then).
func (p *PlatformOutbox) Emit(ctx context.Context, q Querier, ev PlatformEvent) (bool, error) {
	if p == nil {
		return false, nil
	}
	if q == nil {
		return false, errors.New("fleetevents: emit requires a transaction")
	}
	switch ev.EventType {
	case EventProviderAvailabilityChanged, EventProviderVerificationChanged:
		if ev.AggregateType == "" {
			ev.AggregateType = AggregateProvider
		}
	case EventVehicleVerificationChanged:
		if ev.AggregateType == "" {
			ev.AggregateType = AggregateVehicle
		}
	default:
		return false, fmt.Errorf("fleetevents: unsupported platform event %q", ev.EventType)
	}
	ev.SubjectReference = strings.TrimSpace(ev.SubjectReference)
	ev.State = strings.TrimSpace(ev.State)
	if ev.SubjectReference == "" || ev.State == "" {
		return false, errors.New("fleetevents: subject reference and state are required")
	}
	var version int64
	err := q.QueryRow(ctx, fmt.Sprintf(`
		INSERT INTO %[1]s (organization_id, event_type, subject_reference, source_version, last_state)
		VALUES ($1, $2, $3, 1, $4)
		ON CONFLICT (organization_id, event_type, subject_reference) DO UPDATE
		   SET source_version = %[1]s.source_version + 1, last_state = EXCLUDED.last_state, updated_at = now()
		 WHERE %[1]s.last_state IS DISTINCT FROM EXCLUDED.last_state
		RETURNING source_version`, p.versionTable),
		ev.OrganizationID, ev.EventType, ev.SubjectReference, ev.State).Scan(&version)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return false, nil
		}
		return false, fmt.Errorf("fleetevents: next source version: %w", err)
	}
	envelope, err := p.envelope(ev, version)
	if err != nil {
		return false, err
	}
	body, err := json.Marshal(envelope)
	if err != nil {
		return false, err
	}
	if _, err := q.Exec(ctx, fmt.Sprintf(`
		INSERT INTO %s (id, event_type, schema_version, aggregate_type, aggregate_id, payload,
			status, available_at, attempts, created_at)
		VALUES ($1, $2, 1, $3, $4, $5, $6, now(), 0, now())`, p.outboxTable),
		envelope.EventID, envelope.EventType, envelope.Aggregate.Type, envelope.Aggregate.ID, body, outbox.StatusPending); err != nil {
		return false, fmt.Errorf("fleetevents: append platform event: %w", err)
	}
	return true, nil
}

// EmitForOrganizations emits the same change once per organization. An
// empty list emits nothing (the provider works for no Fleet organization).
func (p *PlatformOutbox) EmitForOrganizations(ctx context.Context, q Querier, organizations []string, ev PlatformEvent) error {
	if p == nil {
		return nil
	}
	seen := map[string]bool{}
	for _, org := range organizations {
		org = strings.TrimSpace(org)
		if org == "" || seen[org] {
			continue
		}
		seen[org] = true
		ev.OrganizationID = org
		if _, err := p.Emit(ctx, q, ev); err != nil {
			return err
		}
	}
	return nil
}

// EmitForLinkedOrganizations looks up the organizations with
// organizationsQuery (one row, one text[] column, taking args) in the same
// transaction and emits the change once per organization.
func (p *PlatformOutbox) EmitForLinkedOrganizations(ctx context.Context, q Querier, organizationsQuery string, args []any, ev PlatformEvent) error {
	if p == nil {
		return nil
	}
	var organizations []string
	if err := q.QueryRow(ctx, organizationsQuery, args...).Scan(&organizations); err != nil {
		return fmt.Errorf("fleetevents: linked organizations: %w", err)
	}
	return p.EmitForOrganizations(ctx, q, organizations, ev)
}

func (p *PlatformOutbox) envelope(ev PlatformEvent, version int64) (Envelope, error) {
	data := PlatformEventData{SubjectReference: ev.SubjectReference, SourceVersion: version, Status: ev.State,
		ReasonCode: ev.ReasonCode, ProviderID: ev.ProviderID, VehicleID: ev.VehicleID, OwnerService: ev.OwnerService}
	if ev.EventType == EventProviderAvailabilityChanged {
		data.AvailabilityState = ev.State
	} else {
		data.VerificationState = ev.State
	}
	raw, err := json.Marshal(data)
	if err != nil {
		return Envelope{}, err
	}
	occurred := ev.OccurredAt
	if occurred.IsZero() {
		occurred = p.now()
	}
	actor := Actor{Type: ev.ActorType, ID: ev.ActorID}
	if actor.Type == "" {
		actor = Actor{Type: "service", ID: p.producer}
	}
	eventID := "evt_" + uuid.NewString()
	correlation := ev.CorrelationID
	if correlation == "" {
		correlation = eventID
	}
	return Envelope{EventID: eventID, EventType: ev.EventType, SchemaVersion: 1, OccurredAt: occurred.UTC(),
		Producer: p.producer, Aggregate: Aggregate{Type: ev.AggregateType, ID: ev.SubjectReference, Version: version},
		OrganizationID: ev.OrganizationID, Actor: actor, CorrelationID: correlation, Data: raw,
		Metadata: Metadata{Classification: "internal", RetentionClass: "operational"}}, nil
}

// Relay builds the shared/go/outbox signed relay that delivers this
// producer's rows to Fleet. fleetBaseURL is a bare origin.
func (p *PlatformOutbox) Relay(db outbox.Querier, fleetBaseURL string, secret []byte, timeout time.Duration, onError func(error)) (*outbox.Worker, error) {
	store, err := outbox.NewStore(db, p.outboxTable)
	if err != nil {
		return nil, err
	}
	publisher, err := outbox.NewHTTPPublisher(fleetBaseURL, PlatformEventsPath, p.producer, secret, timeout)
	if err != nil {
		return nil, err
	}
	return outbox.NewWorker(store, publisher, outbox.WorkerConfig{Owner: p.producer + "-fleet-platform-relay", OnError: onError}), nil
}

// NormalizeVerificationState maps common provider-service status words onto
// the normalized verification states ("" when the word is not a decision).
func NormalizeVerificationState(status string) string {
	switch strings.ToUpper(strings.TrimSpace(status)) {
	case "VERIFIED", "APPROVED", "VALID", "COMPLETE", "COMPLIANT", "CERTIFIED", "ELIGIBLE":
		return VerificationVerified
	case "PENDING", "PENDING_VERIFICATION", "PENDING_REVIEW", "SUBMITTED", "UNVERIFIED":
		return VerificationPending
	case "REJECTED", "FAILED":
		return VerificationRejected
	case "SUSPENDED", "REVOKED":
		return VerificationSuspended
	case "EXPIRED":
		return VerificationExpired
	}
	return ""
}
