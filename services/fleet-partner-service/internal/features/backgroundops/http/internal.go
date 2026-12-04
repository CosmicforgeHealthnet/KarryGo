package http

import (
	"context"
	"errors"
	"net/http"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/middleware"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/deadletters"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
)

// worker_operations.* (service-global jobs: organization_id IS NULL) sit
// behind the internal route class, which has already applied HMAC service
// authentication (including timestamp freshness) and the nonce replay gate
// -- the same "an existing internal/platform-operator authorization
// mechanism" every other cross-tenant-adjacent surface in this service
// uses (see documents/http/internal.go). What this adds is the per-route
// caller allowlist: holding a valid service secret proves who you are, not
// that you may operate on platform-scoped jobs.
//
// This deliberately does NOT expose other organizations' tenant-scoped
// jobs/tasks -- every method below is hardcoded to organizationID="" (the
// platform scope), never a caller-supplied organization. Cross-tenant
// visibility into ANY specific organization's jobs is out of scope; that
// would be a materially larger privilege-escalation surface than "service-
// global jobs" in the master specification calls for.

// InternalHandler serves the service-to-service worker-operations surface.
type InternalHandler struct {
	jobs      JobQueue
	scheduler ScheduledTasks
	outbox    Outbox
	allowed   map[string]bool
	// W7: optional Section 61 delivery and job-type controls. Nil leaves the
	// routes answering 503 (not configured), never panicking.
	deliveries  EventDeliveries
	jobControls JobTypeControls
	deadLetters DeadLetters
}

// DeadLetters is the generic dead-letter register (spec 57.7).
type DeadLetters interface {
	List(ctx context.Context, f deadletters.Filter) ([]deadletters.Message, error)
	Resolve(ctx context.Context, id, operator, note, requestID string) (deadletters.Message, error)
}

// WithDeadLetters attaches the dead-letter register; without it the two
// dead-letter routes answer 503.
func (h *InternalHandler) WithDeadLetters(store DeadLetters) *InternalHandler {
	h.deadLetters = store
	return h
}

// NewInternalHandler builds the handler with a caller allowlist. outbox may
// be nil (e.g. in a composition that never wires the outbox repository);
// the two Section 29 operational routes that use it degrade to a safe 503
// rather than a nil-pointer panic — see requireOutbox.
func NewInternalHandler(jobQueue JobQueue, schedulerRepo ScheduledTasks, outbox Outbox, allowedCallers []string) *InternalHandler {
	allowed := map[string]bool{}
	for _, caller := range allowedCallers {
		if name := strings.TrimSpace(caller); name != "" {
			allowed[name] = true
		}
	}
	return &InternalHandler{jobs: jobQueue, scheduler: schedulerRepo, outbox: outbox, allowed: allowed}
}

// InternalRoutes is the HMAC-authenticated worker-operations surface,
// mounted under /internal/fleet-partner/v1 by the composition root.
func InternalRoutes() []Route {
	return []Route{
		{Method: "GET", Path: "/worker-operations/jobs", OperationID: "listPlatformJobs"},
		{Method: "GET", Path: "/worker-operations/jobs/:jobId", OperationID: "getPlatformJob"},
		{Method: "GET", Path: "/worker-operations/jobs/:jobId/attempts", OperationID: "listPlatformJobAttempts"},
		{Method: "POST", Path: "/worker-operations/jobs/:jobId/retry", OperationID: "retryPlatformJob"},
		{Method: "POST", Path: "/worker-operations/jobs/:jobId/cancel", OperationID: "cancelPlatformJob"},
		{Method: "GET", Path: "/worker-operations/scheduled-tasks", OperationID: "listPlatformScheduledTasks"},
		{Method: "GET", Path: "/worker-operations/scheduled-tasks/:taskId", OperationID: "getPlatformScheduledTask"},
		{Method: "GET", Path: "/worker-operations/scheduled-tasks/:taskId/runs", OperationID: "listPlatformScheduledTaskRuns"},
		{Method: "POST", Path: "/worker-operations/scheduled-tasks/:taskId/enable", OperationID: "enablePlatformScheduledTask"},
		{Method: "POST", Path: "/worker-operations/scheduled-tasks/:taskId/disable", OperationID: "disablePlatformScheduledTask"},
		{Method: "POST", Path: "/worker-operations/scheduled-tasks/:taskId/run-now", OperationID: "runPlatformScheduledTaskNow"},

		// Section 29 operational surface: platform-wide backlog visibility
		// and dead-lettered-event replay. Deliberately read-mostly — the
		// only mutation is replaying a SPECIFIC already-dead-lettered
		// record by ID, mirroring retryPlatformJob's own scope (never a
		// bulk/blind replay-everything operation).
		{Method: "GET", Path: "/operations/backlogs", OperationID: "getPlatformBacklogs"},
		{Method: "POST", Path: "/operations/outbox/replay", OperationID: "replayOutboxRecord"},

		// W7 (Sections 61.9, 62): per-consumer event delivery and per-job-
		// type controls. Every mutation needs a reason and is audited.
		{Method: "GET", Path: "/operations/event-consumers", OperationID: "listEventConsumers"},
		{Method: "POST", Path: "/operations/event-consumers/:consumer/pause", OperationID: "pauseEventConsumer"},
		{Method: "POST", Path: "/operations/event-consumers/:consumer/resume", OperationID: "resumeEventConsumer"},
		{Method: "GET", Path: "/operations/event-consumers/:consumer/dead-letters", OperationID: "listEventConsumerDeadLetters"},
		{Method: "POST", Path: "/operations/event-consumers/:consumer/replay", OperationID: "replayEventRange"},
		{Method: "POST", Path: "/operations/event-deliveries/:deliveryId/replay", OperationID: "replayEventDelivery"},
		{Method: "GET", Path: "/operations/job-types", OperationID: "listJobTypeControls"},
		{Method: "POST", Path: "/operations/job-types/:jobType/pause", OperationID: "pauseJobType"},
		{Method: "POST", Path: "/operations/job-types/:jobType/resume", OperationID: "resumeJobType"},
		// Spec 57.7 dead-letter register: every dead-lettered job, outbox event,
		// inbox event, webhook delivery and feature operation (X2), and audited resolution.
		{Method: "GET", Path: "/operations/dead-letters", OperationID: "listDeadLetters"},
		{Method: "POST", Path: "/operations/dead-letters/:deadLetterId/resolve", OperationID: "resolveDeadLetter"},
	}
}

// RegisterInternalRoutes mounts the worker-operations routes.
func RegisterInternalRoutes(group *gin.RouterGroup, handler *InternalHandler) {
	for _, route := range InternalRoutes() {
		group.Handle(route.Method, route.Path, handler.dispatch(route.OperationID))
	}
}

func (h *InternalHandler) dispatch(operationID string) gin.HandlerFunc {
	handlers := map[string]gin.HandlerFunc{
		"listPlatformJobs":              h.listJobs,
		"getPlatformJob":                h.getJob,
		"listPlatformJobAttempts":       h.listJobAttempts,
		"retryPlatformJob":              h.retryJob,
		"cancelPlatformJob":             h.cancelJob,
		"listPlatformScheduledTasks":    h.listScheduledTasks,
		"getPlatformScheduledTask":      h.getScheduledTask,
		"listPlatformScheduledTaskRuns": h.listScheduledTaskRuns,
		"enablePlatformScheduledTask":   h.enableScheduledTask,
		"disablePlatformScheduledTask":  h.disableScheduledTask,
		"runPlatformScheduledTaskNow":   h.runScheduledTaskNow,
		"getPlatformBacklogs":           h.getBacklogs,
		"replayOutboxRecord":            h.replayOutboxRecord,
		"listEventConsumers":            h.listEventConsumers,
		"pauseEventConsumer":            h.pauseEventConsumer,
		"resumeEventConsumer":           h.resumeEventConsumer,
		"listEventConsumerDeadLetters":  h.listEventConsumerDeadLetters,
		"replayEventRange":              h.replayEventRange,
		"replayEventDelivery":           h.replayEventDelivery,
		"listJobTypeControls":           h.listJobTypeControls,
		"pauseJobType":                  h.pauseJobType,
		"resumeJobType":                 h.resumeJobType,
		"listDeadLetters":               h.listDeadLetters,
		"resolveDeadLetter":             h.resolveDeadLetter,
	}
	handler, ok := handlers[operationID]
	if !ok {
		panic("backgroundops: no internal handler registered for operation " + operationID)
	}
	return handler
}

func (h *InternalHandler) requireAllowedCaller(c *gin.Context) bool {
	caller := c.GetString(middleware.ServiceCallerKey)
	if !h.allowed[caller] {
		respond.Error(c, opError(http.StatusForbidden, "caller_not_allowed", "Service is not allowed to call this endpoint."))
		return false
	}
	return true
}

func (h *InternalHandler) listJobs(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	limit := 0
	if raw := strings.TrimSpace(c.Query("limit")); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil {
			limit = parsed
		}
	}
	items, err := h.jobs.List(c.Request.Context(), "", jobs.ListFilter{
		Status: c.Query("status"), JobType: c.Query("jobType"), Limit: limit,
	})
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	views := make([]JobView, 0, len(items))
	for _, item := range items {
		views = append(views, newJobView(item))
	}
	respond.OK(c, gin.H{"jobs": views})
}

func (h *InternalHandler) getJob(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	item, err := h.jobs.Get(c.Request.Context(), "", c.Param("jobId"))
	if err != nil {
		respond.Error(c, apperrors.NotFound("Not found.", err))
		return
	}
	respond.OK(c, newJobView(item))
}

func (h *InternalHandler) listJobAttempts(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	attempts, err := h.jobs.ListAttempts(c.Request.Context(), "", c.Param("jobId"))
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	views := make([]AttemptView, 0, len(attempts))
	for _, attempt := range attempts {
		views = append(views, newAttemptView(attempt))
	}
	respond.OK(c, gin.H{"attempts": views})
}

func (h *InternalHandler) retryJob(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	if err := h.jobs.Replay(c.Request.Context(), "", c.Param("jobId")); err != nil {
		respond.Error(c, opError(http.StatusNotFound, "not_dead_lettered", "The record is not dead-lettered."))
		return
	}
	item, err := h.jobs.Get(c.Request.Context(), "", c.Param("jobId"))
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, newJobView(item))
}

func (h *InternalHandler) cancelJob(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	if err := h.jobs.Cancel(c.Request.Context(), "", c.Param("jobId")); err != nil {
		respond.Error(c, opError(http.StatusConflict, "not_cancellable", "The job cannot be cancelled in its current state."))
		return
	}
	item, err := h.jobs.Get(c.Request.Context(), "", c.Param("jobId"))
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, newJobView(item))
}

func (h *InternalHandler) listScheduledTasks(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	limit := 0
	if raw := strings.TrimSpace(c.Query("limit")); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil {
			limit = parsed
		}
	}
	tasks, err := h.scheduler.List(c.Request.Context(), "", limit)
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	views := make([]TaskView, 0, len(tasks))
	for _, task := range tasks {
		views = append(views, newTaskView(task))
	}
	respond.OK(c, gin.H{"scheduledTasks": views})
}

func (h *InternalHandler) getScheduledTask(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	task, err := h.scheduler.Get(c.Request.Context(), "", c.Param("taskId"))
	if err != nil {
		respond.Error(c, apperrors.NotFound("Not found.", err))
		return
	}
	respond.OK(c, newTaskView(task))
}

func (h *InternalHandler) listScheduledTaskRuns(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	limit := 0
	if raw := strings.TrimSpace(c.Query("limit")); raw != "" {
		if parsed, err := strconv.Atoi(raw); err == nil {
			limit = parsed
		}
	}
	runs, err := h.scheduler.ListRuns(c.Request.Context(), "", c.Param("taskId"), limit)
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	views := make([]RunView, 0, len(runs))
	for _, run := range runs {
		views = append(views, newRunView(run))
	}
	respond.OK(c, gin.H{"runs": views})
}

type internalExpectedVersionBody struct {
	ExpectedVersion int64 `json:"expectedVersion"`
}

func (h *InternalHandler) enableScheduledTask(c *gin.Context) {
	h.setEnabled(c, true)
}

func (h *InternalHandler) disableScheduledTask(c *gin.Context) {
	h.setEnabled(c, false)
}

func (h *InternalHandler) setEnabled(c *gin.Context, enabled bool) {
	if !h.requireAllowedCaller(c) {
		return
	}
	var body internalExpectedVersionBody
	if err := c.ShouldBindJSON(&body); err != nil || body.ExpectedVersion < 1 {
		respond.Error(c, opError(http.StatusBadRequest, "expected_version_required", "expectedVersion is required."))
		return
	}
	task, err := h.scheduler.SetEnabled(c.Request.Context(), "", c.Param("taskId"), enabled,
		body.ExpectedVersion, c.GetString(middleware.ServiceCallerKey))
	if err != nil {
		respond.Error(c, opError(http.StatusConflict, "version_conflict", "The scheduled task changed elsewhere. Reload it before retrying."))
		return
	}
	respond.OK(c, newTaskView(task))
}

func (h *InternalHandler) runScheduledTaskNow(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	var body internalExpectedVersionBody
	if err := c.ShouldBindJSON(&body); err != nil || body.ExpectedVersion < 1 {
		respond.Error(c, opError(http.StatusBadRequest, "expected_version_required", "expectedVersion is required."))
		return
	}
	task, err := h.scheduler.RunNow(c.Request.Context(), "", c.Param("taskId"),
		body.ExpectedVersion, c.GetString(middleware.ServiceCallerKey))
	if err != nil {
		respond.Error(c, opError(http.StatusConflict, "version_conflict", "The scheduled task changed elsewhere. Reload it before retrying."))
		return
	}
	respond.OK(c, newTaskView(task))
}

func (h *InternalHandler) requireOutbox(c *gin.Context) bool {
	if h.outbox == nil {
		respond.Error(c, opError(http.StatusServiceUnavailable, "outbox_not_configured", "The outbox is not configured."))
		return false
	}
	return true
}

// getBacklogs is the Section 29 operational dashboard read: platform-wide
// job and outbox backlog/staleness counters, the same figures readiness
// already gates on (see cmd/main.go's job_stale_leases/job_dead_letter_
// backlog/outbox_backlog checks) exposed for an operator to inspect
// on-demand rather than only at a pass/fail readiness boundary.
func (h *InternalHandler) getBacklogs(c *gin.Context) {
	if !h.requireAllowedCaller(c) {
		return
	}
	ctx := c.Request.Context()
	body := gin.H{}
	if h.jobs != nil {
		counts, err := h.jobs.Counts(ctx)
		if err != nil {
			respond.Error(c, apperrors.Internal("The worker operation failed.", err))
			return
		}
		deadLetter, err := h.jobs.DeadLetterCount(ctx)
		if err != nil {
			respond.Error(c, apperrors.Internal("The worker operation failed.", err))
			return
		}
		body["jobs"] = gin.H{"byStatus": counts, "deadLettered": deadLetter}
	}
	if h.outbox != nil {
		pending, err := h.outbox.PendingCount(ctx)
		if err != nil {
			respond.Error(c, apperrors.Internal("The worker operation failed.", err))
			return
		}
		oldestAge, err := h.outbox.OldestPendingAge(ctx)
		if err != nil {
			respond.Error(c, apperrors.Internal("The worker operation failed.", err))
			return
		}
		body["outbox"] = gin.H{"pending": pending, "oldestPendingAgeSeconds": oldestAge.Seconds()}
	}
	respond.OK(c, body)
}

type replayOutboxRequestBody struct {
	RecordID string `json:"recordId"`
}

// replayOutboxRecord returns exactly one dead-lettered outbox record to
// PENDING, by ID — never a bulk/blind "replay everything," mirroring
// retryPlatformJob's own per-record scope.
func (h *InternalHandler) replayOutboxRecord(c *gin.Context) {
	if !h.requireAllowedCaller(c) || !h.requireOutbox(c) {
		return
	}
	var body replayOutboxRequestBody
	if err := c.ShouldBindJSON(&body); err != nil || strings.TrimSpace(body.RecordID) == "" {
		respond.Error(c, opError(http.StatusBadRequest, "record_id_required", "recordId is required."))
		return
	}
	if err := h.outbox.ReplayDeadLettered(c.Request.Context(), body.RecordID); err != nil {
		if err == events.ErrOutboxRecordNotFound {
			respond.Error(c, opError(http.StatusNotFound, "not_dead_lettered", "The record is not dead-lettered."))
			return
		}
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.OK(c, gin.H{"status": "REPLAYED", "recordId": body.RecordID})
}

// opError builds a standard error carrying the route's stable machine code.
// The worker-operations surface has no service caller in the monorepo, so it
// keeps no deprecated top-level alias (FLEET-6h).
func opError(status int, code, message string) *apperrors.Error {
	appErr := apperrors.New(status, apperrors.Code(code), message, nil)
	appErr.Retryable = status == http.StatusServiceUnavailable
	return appErr
}

func (h *InternalHandler) requireDeadLetters(c *gin.Context) bool {
	if h.deadLetters == nil {
		respond.Error(c, opError(http.StatusServiceUnavailable, "dead_letters_unavailable", "The dead-letter register is not configured."))
		return false
	}
	return true
}

// listDeadLetters lists the register: open entries by default,
// ?resolved=true for resolved ones; filters sourceType and organizationId.
func (h *InternalHandler) listDeadLetters(c *gin.Context) {
	if !h.requireAllowedCaller(c) || !h.requireDeadLetters(c) {
		return
	}
	limit, _ := strconv.Atoi(c.Query("limit"))
	items, err := h.deadLetters.List(c.Request.Context(), deadletters.Filter{SourceType: c.Query("sourceType"),
		OrganizationID: c.Query("organizationId"), Resolved: strings.EqualFold(c.Query("resolved"), "true"), Limit: limit})
	if errors.Is(err, deadletters.ErrUnknownSource) {
		respond.Error(c, opError(http.StatusUnprocessableEntity, "unknown_source_type",
			"sourceType must be one of: "+strings.Join(deadletters.SourceTypes(), ", ")+"."))
		return
	}
	if err != nil {
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
		return
	}
	respond.List(c, items, "")
}

type resolveDeadLetterBody struct {
	ResolutionNote string `json:"resolutionNote"`
}

// resolveDeadLetter closes one open entry with the operator's note. The
// resolution is audited with the calling service as the actor.
func (h *InternalHandler) resolveDeadLetter(c *gin.Context) {
	if !h.requireAllowedCaller(c) || !h.requireDeadLetters(c) {
		return
	}
	var body resolveDeadLetterBody
	if err := c.ShouldBindJSON(&body); err != nil {
		respond.Error(c, opError(http.StatusBadRequest, "resolution_note_required", "resolutionNote is required."))
		return
	}
	message, err := h.deadLetters.Resolve(c.Request.Context(), c.Param("deadLetterId"),
		c.GetString(middleware.ServiceCallerKey), body.ResolutionNote, c.GetHeader("X-Request-ID"))
	switch {
	case errors.Is(err, deadletters.ErrInvalid):
		respond.Error(c, opError(http.StatusUnprocessableEntity, "resolution_note_required", "A resolution note of 1-1000 characters is required."))
	case errors.Is(err, deadletters.ErrNotFound):
		respond.Error(c, opError(http.StatusNotFound, "dead_letter_not_open", "No open dead-letter entry has that id."))
	case err != nil:
		respond.Error(c, apperrors.Internal("The worker operation failed.", err))
	default:
		respond.OK(c, message)
	}
}
