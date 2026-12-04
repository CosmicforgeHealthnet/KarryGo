package synchronization

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
)

// PlatformEventsPath is the internal ingest route for the platform's
// provider/vehicle state events (W7, gap 60-2).
const PlatformEventsPath = "/platform-events"

// platformEventConsumer is the inbox consumer name of the ingest route.
const platformEventConsumer = "fleet-platform-events"

// PlatformEventTypes are the event types the ingest route accepts (stored
// names; the Section 61 names without ".v1" are accepted too).
var PlatformEventTypes = map[string]bool{
	"provider.availability.changed.v1": true,
	"provider.verification.changed.v1": true,
	"vehicle.verification.changed.v1":  true,
}

// ErrPlatformEventRejected marks a permanent rejection (422).
var ErrPlatformEventRejected = errors.New("synchronization: platform event rejected")

// IngestPlatformEvent applies one provider.availability.changed,
// provider.verification.changed or vehicle.verification.changed event:
// inbox dedupe by event id, producer must equal the authenticated caller and
// be authorized for the type in the event registry, then the synchronization
// projection for (organization, type, producer, subject) moves forward by
// source version (gaps and same-version conflicts open reconciliation
// cases). Returns "PROCESSED", "DUPLICATE" or "IGNORED" (subject not
// managed by any Fleet organization; recorded, nothing projected).
func (s *Service) IngestPlatformEvent(ctx context.Context, caller string, raw []byte) (string, error) {
	if !s.flags.Enabled || s.flags.KillSwitch {
		return "", apperrors.Unavailable("Platform event ingestion is disabled.", nil)
	}
	var envelope events.Envelope
	if err := json.Unmarshal(raw, &envelope); err != nil {
		return "", fmt.Errorf("%w: malformed envelope", ErrPlatformEventRejected)
	}
	if !strings.HasSuffix(envelope.EventType, ".v1") && PlatformEventTypes[envelope.EventType+".v1"] {
		envelope.EventType += ".v1"
	}
	if !PlatformEventTypes[envelope.EventType] {
		return "", fmt.Errorf("%w: unsupported event type", ErrPlatformEventRejected)
	}
	if envelope.EventID == "" || envelope.Producer != caller {
		return "", fmt.Errorf("%w: event id required and producer must be the calling service", ErrPlatformEventRejected)
	}
	ctx = events.ContextForInbound(ctx, envelope)
	inbox := events.NewInboxRepository(s.pool)
	if events.IsFutureSchemaVersion(envelope.EventType, envelope.SchemaVersion) {
		// Section 66 EVT-003: quarantined (FAILED inbox entry -> dead-letter
		// register, redacted code) and rejected; no projection changes.
		_ = inbox.Quarantine(ctx, nil, platformEventConsumer, envelope.EventID, envelope.EventType,
			envelope.SchemaVersion, envelope.Payload, events.InboxErrorUnsupportedSchema)
		return "", fmt.Errorf("%w: %s", ErrPlatformEventRejected, events.InboxErrorUnsupportedSchema)
	}
	var data events.ContractPayload
	if err := json.Unmarshal(envelope.Payload, &data); err != nil {
		return "", fmt.Errorf("%w: malformed data", ErrPlatformEventRejected)
	}
	// Resolve the subject against Fleet's own records. A provider or vehicle
	// Fleet does not manage is accepted and ignored (recorded in the inbox so
	// a redelivery is a duplicate), never rejected or retried: producers emit
	// for every organization they know, and verification-compliance-service
	// cannot know the organization at all.
	subject, err := s.resolvePlatformSubject(ctx, caller, envelope, data)
	if err != nil {
		return "", err
	}
	if subject.found && envelope.OrganizationID == "" {
		envelope.OrganizationID = subject.organizationID
	}
	if subject.found {
		if err := events.ValidateEnvelope(envelope); err != nil {
			return "", fmt.Errorf("%w: %v", ErrPlatformEventRejected, err)
		}
	}
	outcome := "PROCESSED"
	if !subject.found {
		outcome = "IGNORED"
	}
	err = database.WithinTx(ctx, s.pool, func(tx pgx.Tx) error {
		if err := inbox.Begin(ctx, tx, platformEventConsumer, envelope.EventID, envelope.EventType, envelope.SchemaVersion, envelope.Payload); err != nil {
			if errors.Is(err, events.ErrDuplicateEvent) {
				outcome = "DUPLICATE"
				return nil
			}
			if errors.Is(err, events.ErrPayloadMismatch) {
				return fmt.Errorf("%w: event id reused with a different payload", ErrPlatformEventRejected)
			}
			return err
		}
		if subject.found {
			if err := s.ApplyTx(ctx, tx, envelope); err != nil {
				return err
			}
			if envelope.EventType == "provider.availability.changed.v1" {
				if err := upsertAvailabilityProjection(ctx, tx, envelope, data, subject); err != nil {
					return err
				}
			}
		}
		return inbox.MarkProcessed(ctx, tx, platformEventConsumer, envelope.EventID)
	})
	return outcome, err
}

// platformSubject is the Fleet record a platform event is about.
type platformSubject struct {
	found           bool
	organizationID  string
	membershipID    string
	providerService string
	providerID      string
}

// liveMembershipStatuses are the membership states a provider still works
// for the organization in (the one-live-membership index set).
var liveMembershipStatuses = []string{"PENDING_PROVIDER_ACCEPTANCE", "PENDING_SETUP", "ACTIVE", "TEMPORARILY_UNAVAILABLE", "SUSPENDED", "ENDING"}

// providerServices are the services whose provider ids Fleet memberships hold.
var providerServices = map[string]bool{"driver-dispatch-delivery-service": true, "driver-taxi-service": true, "driver-hauling-service": true}

func (s *Service) resolvePlatformSubject(ctx context.Context, caller string, envelope events.Envelope, data events.ContractPayload) (platformSubject, error) {
	subjectRef := strings.TrimSpace(data.SubjectReference)
	if subjectRef == "" {
		return platformSubject{}, fmt.Errorf("%w: subjectReference is required", ErrPlatformEventRejected)
	}
	if envelope.EventType == "vehicle.verification.changed.v1" {
		var subject platformSubject
		err := s.pool.QueryRow(ctx, `SELECT organization_id FROM fleet_partner_assets
			WHERE platform_vehicle_id = $1 AND ($2 = '' OR organization_id = $2) AND lifecycle_status = 'ACTIVE'
			ORDER BY created_at DESC LIMIT 1`, subjectRef, envelope.OrganizationID).Scan(&subject.organizationID)
		if errors.Is(err, pgx.ErrNoRows) {
			return platformSubject{}, nil
		}
		subject.found = err == nil
		return subject, err
	}
	service := caller
	if !providerServices[service] {
		// verification-compliance-service reports for the provider service
		// that owns the provider.
		service = strings.TrimSpace(data.OwnerService)
	}
	if !providerServices[service] {
		return platformSubject{}, nil
	}
	subject := platformSubject{providerService: service, providerID: subjectRef}
	err := s.pool.QueryRow(ctx, `SELECT id, organization_id FROM fleet_partner_organization_provider_memberships
		WHERE provider_service = $1 AND provider_id = $2 AND ($3 = '' OR organization_id = $3) AND status = ANY($4::text[])
		ORDER BY updated_at DESC LIMIT 1`, service, subjectRef, envelope.OrganizationID, liveMembershipStatuses).
		Scan(&subject.membershipID, &subject.organizationID)
	if errors.Is(err, pgx.ErrNoRows) {
		return platformSubject{}, nil
	}
	if err != nil {
		return platformSubject{}, err
	}
	subject.found = true
	return subject, nil
}

// availabilityStates are the normalized states a provider service reports.
var availabilityStates = map[string]bool{"ONLINE": true, "OFFLINE": true, "UNAVAILABLE": true}

// upsertAvailabilityProjection moves the membership's reported provider
// state forward by source version (spec 57.2). An unknown state word is not
// projected; the synchronization projection still records the event.
func upsertAvailabilityProjection(ctx context.Context, tx pgx.Tx, envelope events.Envelope, data events.ContractPayload, subject platformSubject) error {
	state := strings.ToUpper(strings.TrimSpace(data.AvailabilityState))
	if state == "" {
		state = strings.ToUpper(strings.TrimSpace(data.Status))
	}
	if !availabilityStates[state] || subject.membershipID == "" {
		return nil
	}
	_, err := tx.Exec(ctx, `INSERT INTO fleet_partner_provider_availability_projections
		(membership_id, organization_id, provider_service, provider_id, availability_state, reason_code, last_event_id, source_version, reported_at)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
		ON CONFLICT (membership_id) DO UPDATE SET organization_id = EXCLUDED.organization_id,
		  provider_service = EXCLUDED.provider_service, provider_id = EXCLUDED.provider_id,
		  availability_state = EXCLUDED.availability_state, reason_code = EXCLUDED.reason_code,
		  last_event_id = EXCLUDED.last_event_id, source_version = EXCLUDED.source_version,
		  reported_at = EXCLUDED.reported_at, updated_at = now()
		WHERE fleet_partner_provider_availability_projections.source_version < EXCLUDED.source_version`,
		subject.membershipID, subject.organizationID, subject.providerService, subject.providerID, state,
		data.ReasonCode, envelope.EventID, data.SourceVersion, envelope.OccurredAt.UTC())
	return err
}

// PlatformEventHandler serves POST /internal/fleet-partner/v1/platform-events.
type PlatformEventHandler struct {
	s       *Service
	allowed map[string]bool
}

// NewPlatformEventHandler builds the handler with its caller allowlist.
func NewPlatformEventHandler(s *Service, callers []string) *PlatformEventHandler {
	allowed := map[string]bool{}
	for _, caller := range callers {
		if name := strings.TrimSpace(caller); name != "" {
			allowed[name] = true
		}
	}
	return &PlatformEventHandler{s: s, allowed: allowed}
}

// RegisterInternalRoutes mounts the ingest route.
func (h *PlatformEventHandler) RegisterInternalRoutes(g *gin.RouterGroup) {
	g.POST(PlatformEventsPath, h.ingest)
}

func (h *PlatformEventHandler) ingest(c *gin.Context) {
	caller := c.GetString(middleware.ServiceCallerKey)
	if !h.allowed[caller] {
		respond.Error(c, apperrors.Forbidden("Service is not allowed to call this endpoint.", nil))
		return
	}
	raw, err := c.GetRawData()
	if err != nil || len(raw) == 0 || len(raw) > 64*1024 {
		respond.Error(c, apperrors.New(http.StatusUnprocessableEntity, apperrors.Code("validation_failed"), "The event body is invalid.", nil))
		return
	}
	outcome, err := h.s.IngestPlatformEvent(c.Request.Context(), caller, raw)
	if err != nil {
		if errors.Is(err, ErrPlatformEventRejected) {
			respond.Error(c, apperrors.New(http.StatusUnprocessableEntity, apperrors.Code("event_rejected"), "The event was rejected.", err))
			return
		}
		respond.Error(c, err)
		return
	}
	respond.JSON(c, http.StatusAccepted, gin.H{"accepted": true, "duplicate": outcome == "DUPLICATE", "ignored": outcome == "IGNORED"})
}
