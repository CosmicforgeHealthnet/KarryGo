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
// cases). Returns "PROCESSED" or "DUPLICATE".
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
	if err := events.ValidateEnvelope(envelope); err != nil {
		return "", fmt.Errorf("%w: %v", ErrPlatformEventRejected, err)
	}
	outcome := "PROCESSED"
	err := database.WithinTx(ctx, s.pool, func(tx pgx.Tx) error {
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
		if err := s.ApplyTx(ctx, tx, envelope); err != nil {
			return err
		}
		return inbox.MarkProcessed(ctx, tx, platformEventConsumer, envelope.EventID)
	})
	return outcome, err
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
	respond.JSON(c, http.StatusAccepted, gin.H{"accepted": true, "duplicate": outcome == "DUPLICATE"})
}
