package http

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
)

// EventDeliveries is the operator surface of per-consumer event delivery
// (events.DeliveryRepository satisfies it).
type EventDeliveries interface {
	ConsumerStatuses(ctx context.Context) ([]events.ConsumerStatus, error)
	SetConsumerPaused(ctx context.Context, consumer string, paused bool, action events.OperatorAction) error
	ListDeadLettered(ctx context.Context, consumer string, limit int) ([]events.Delivery, error)
	ReplayRange(ctx context.Context, replay events.RangeReplay, action events.OperatorAction) (int64, error)
	ReplayDelivery(ctx context.Context, deliveryID int64, action events.OperatorAction) error
}

// JobTypeControls is the operator surface of job-type pause (jobs.Queue
// satisfies it).
type JobTypeControls interface {
	SetJobTypePaused(ctx context.Context, jobType string, paused bool, reason, operator string,
		auditFn func(ctx context.Context, q database.Querier) error) error
	JobTypeControls(ctx context.Context) ([]jobs.JobTypeControl, error)
}

// WithEventOperations wires the W7 operator surfaces.
func (h *InternalHandler) WithEventOperations(deliveries EventDeliveries, controls JobTypeControls) *InternalHandler {
	h.deliveries = deliveries
	h.jobControls = controls
	return h
}

type operatorRequest struct {
	Reason         string   `json:"reason"`
	ActorReference string   `json:"actorReference"`
	From           string   `json:"from"`
	To             string   `json:"to"`
	EventTypes     []string `json:"eventTypes"`
	OrganizationID string   `json:"organizationId"`
}

func (h *InternalHandler) operatorAction(c *gin.Context) (events.OperatorAction, operatorRequest, bool) {
	var body operatorRequest
	if err := c.ShouldBindJSON(&body); err != nil {
		respond.Error(c, opError(http.StatusBadRequest, "validation_failed", "The request body is invalid."))
		return events.OperatorAction{}, body, false
	}
	reason := strings.TrimSpace(body.Reason)
	if len(reason) < 3 || len(reason) > 500 {
		respond.Error(c, opError(http.StatusBadRequest, "reason_required", "A reason of 3 to 500 characters is required."))
		return events.OperatorAction{}, body, false
	}
	return events.OperatorAction{OperatorService: c.GetString(middleware.ServiceCallerKey),
		ActorReference: strings.TrimSpace(body.ActorReference), Reason: reason,
		RequestID: c.GetHeader("X-Request-ID")}, body, true
}

func (h *InternalHandler) requireDeliveries(c *gin.Context) bool {
	if !h.requireAllowedCaller(c) {
		return false
	}
	if h.deliveries == nil {
		respond.Error(c, opError(http.StatusServiceUnavailable, "event_delivery_not_configured", "Event delivery operations are not configured."))
		return false
	}
	return true
}

func (h *InternalHandler) requireJobControls(c *gin.Context) bool {
	if !h.requireAllowedCaller(c) {
		return false
	}
	if h.jobControls == nil {
		respond.Error(c, opError(http.StatusServiceUnavailable, "job_controls_not_configured", "Job type controls are not configured."))
		return false
	}
	return true
}

func (h *InternalHandler) listEventConsumers(c *gin.Context) {
	if !h.requireDeliveries(c) {
		return
	}
	statuses, err := h.deliveries.ConsumerStatuses(c.Request.Context())
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, gin.H{"consumers": statuses})
}

func (h *InternalHandler) pauseEventConsumer(c *gin.Context)  { h.setConsumerPaused(c, true) }
func (h *InternalHandler) resumeEventConsumer(c *gin.Context) { h.setConsumerPaused(c, false) }

func (h *InternalHandler) setConsumerPaused(c *gin.Context, paused bool) {
	if !h.requireDeliveries(c) {
		return
	}
	action, _, ok := h.operatorAction(c)
	if !ok {
		return
	}
	if err := h.deliveries.SetConsumerPaused(c.Request.Context(), c.Param("consumer"), paused, action); err != nil {
		if errors.Is(err, events.ErrConsumerNotFound) {
			respond.Error(c, opError(http.StatusNotFound, "consumer_not_found", "The event consumer does not exist."))
			return
		}
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, gin.H{"consumer": c.Param("consumer"), "paused": paused})
}

func (h *InternalHandler) listEventConsumerDeadLetters(c *gin.Context) {
	if !h.requireDeliveries(c) {
		return
	}
	limit, _ := strconv.Atoi(c.Query("limit"))
	items, err := h.deliveries.ListDeadLettered(c.Request.Context(), c.Param("consumer"), limit)
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	views := make([]gin.H, 0, len(items))
	for _, d := range items {
		views = append(views, gin.H{"deliveryId": d.ID, "eventId": d.EventID, "eventType": d.EventType,
			"aggregateType": d.AggregateType, "aggregateId": d.AggregateID, "aggregateVersion": d.AggregateVersion,
			"attempts": d.Attempts, "lastStatusCode": d.LastStatusCode, "lastError": d.LastError,
			"deadLetteredAt": d.DeadLetteredAt})
	}
	respond.OK(c, gin.H{"items": views})
}

func (h *InternalHandler) replayEventRange(c *gin.Context) {
	if !h.requireDeliveries(c) {
		return
	}
	action, body, ok := h.operatorAction(c)
	if !ok {
		return
	}
	from, errFrom := time.Parse(time.RFC3339, body.From)
	to, errTo := time.Parse(time.RFC3339, body.To)
	if errFrom != nil || errTo != nil || !from.Before(to) {
		respond.Error(c, opError(http.StatusBadRequest, "invalid_range", "from and to must be RFC 3339 times with from before to."))
		return
	}
	queued, err := h.deliveries.ReplayRange(c.Request.Context(), events.RangeReplay{Consumer: c.Param("consumer"),
		From: from, To: to, EventTypes: body.EventTypes, OrganizationID: strings.TrimSpace(body.OrganizationID)}, action)
	if err != nil {
		if errors.Is(err, events.ErrConsumerNotFound) {
			respond.Error(c, opError(http.StatusNotFound, "consumer_not_found", "The event consumer does not exist."))
			return
		}
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, gin.H{"consumer": c.Param("consumer"), "queued": queued, "maxPerRequest": events.MaxReplayRange})
}

func (h *InternalHandler) replayEventDelivery(c *gin.Context) {
	if !h.requireDeliveries(c) {
		return
	}
	id, err := strconv.ParseInt(c.Param("deliveryId"), 10, 64)
	if err != nil {
		respond.Error(c, opError(http.StatusBadRequest, "validation_failed", "deliveryId must be numeric."))
		return
	}
	action, _, ok := h.operatorAction(c)
	if !ok {
		return
	}
	if err := h.deliveries.ReplayDelivery(c.Request.Context(), id, action); err != nil {
		if errors.Is(err, events.ErrDeliveryNotFound) {
			respond.Error(c, opError(http.StatusNotFound, "not_dead_lettered", "The delivery is not dead-lettered."))
			return
		}
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, gin.H{"deliveryId": id, "status": "REPLAYED"})
}

func (h *InternalHandler) listJobTypeControls(c *gin.Context) {
	if !h.requireJobControls(c) {
		return
	}
	controls, err := h.jobControls.JobTypeControls(c.Request.Context())
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, gin.H{"jobTypes": controls})
}

func (h *InternalHandler) pauseJobType(c *gin.Context)  { h.setJobTypePaused(c, true) }
func (h *InternalHandler) resumeJobType(c *gin.Context) { h.setJobTypePaused(c, false) }

func (h *InternalHandler) setJobTypePaused(c *gin.Context, paused bool) {
	if !h.requireJobControls(c) {
		return
	}
	action, _, ok := h.operatorAction(c)
	if !ok {
		return
	}
	jobType := strings.TrimSpace(c.Param("jobType"))
	verb := "job_type.resumed"
	if paused {
		verb = "job_type.paused"
	}
	err := h.jobControls.SetJobTypePaused(c.Request.Context(), jobType, paused, action.Reason, action.OperatorService,
		func(ctx context.Context, q database.Querier) error {
			return events.RecordOperatorAudit(ctx, q, action, verb, "job_type", jobType, nil)
		})
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, gin.H{"jobType": jobType, "paused": paused})
}
