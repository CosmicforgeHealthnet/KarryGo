// Package usecases implements the Section 25D generic export framework.
//
// Generic export code never writes a domain table and never builds
// unrestricted SQL against another feature's schema. It calls a registered
// Exporter, one per dataset, whose adapter lives in internal/app so this
// package never imports another feature's repositories directly — the same
// port-in-composition-root rule bulk imports and orders already follow.
package usecases

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/csv"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/observability"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/stepup"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// Exporter produces one dataset's rows for an export job. Every adapter:
//   - reads through its own domain's usecases/repository, tenant- and
//     branch-scoped exactly as an ordinary list call would be;
//   - returns a fixed, stable column set — never "whatever fields happened
//     to be on the struct";
//   - never returns more than the caller's maxRows bound.
type Exporter interface {
	// Type is the export_type this adapter serves, matching models.ValidExportType.
	Type() string
	// Columns is the fixed CSV header.
	Columns() []string
	// Rows returns up to maxRows data rows (header excluded) for the tenant
	// and filters.
	Rows(ctx context.Context, t tenant.Context, filters map[string]any, maxRows int) ([][]string, error)
}

// DownloadGrant is what a caller receives to fetch a completed export's file.
// It is returned once and never stored, matching the documents download
// contract this mirrors.
type DownloadGrant struct {
	Token       string
	Path        string
	ExpiresAt   time.Time
	ContentType string
	SizeBytes   int64
}

// MediaPort is the narrow slice of the Media authority this package needs:
// write the generated file once, and issue a fresh, short-lived read grant
// each time a caller asks — never a durable link.
type MediaPort interface {
	WriteExportFile(ctx context.Context, t tenant.Context, exportID string, content []byte) (mediaFileID string, err error)
	AuthorizeDownload(ctx context.Context, t tenant.Context, mediaFileID string) (DownloadGrant, error)
}

// Flags gate the write and worker paths. Every one defaults to false.
type Flags struct {
	Enabled       bool
	WritesEnabled bool
	WorkerEnabled bool
	KillSwitch    bool
}

// EventPublisher appends a domain event inside the caller's transaction
// (events.DomainPublisher). Nil publishes nothing.
type EventPublisher interface {
	Publish(ctx context.Context, tx pgx.Tx, eventType, aggregateType, aggregateID string, aggregateVersion int64, organizationID, correlationID string, payload any) error
}

// Options configure the export service.
type Options struct {
	Pool       *pgxpool.Pool
	Repository Store
	// Events announces export.requested/completed/expired (Section 61.8,
	// X3) in the transaction of each change.
	Events EventPublisher
	// Exporters is keyed by export type. A type recognized by
	// models.ValidExportType with no registered adapter here still refuses
	// at request time — recognizing the type and having wired an adapter for
	// it are two different facts.
	Exporters map[string]Exporter
	Media     MediaPort
	Metrics   *observability.Metrics
	Flags     Flags
	// MaxRows bounds one export's generation. A dataset with more rows than
	// this is truncated to the bound rather than the job failing outright.
	MaxRows int
	// RetentionTTL is how long a READY export stays downloadable before the
	// expiry worker marks it EXPIRED.
	RetentionTTL time.Duration
	Now          func() time.Time
	// Requesters re-checks, when the worker picks a job up, that the person
	// who requested it still holds the permissions it needs (Section 66
	// EXP-001). Nil skips the check (unit wiring only; production sets it).
	Requesters RequesterAuthority
}

// RequesterDecision is the requester re-check outcome.
type RequesterDecision int

const (
	// RequesterNotAPerson: the job was requested by a workflow or service
	// (a privacy request, an admin command), which was authorised when it
	// was raised; there is no person whose access could have changed.
	RequesterNotAPerson RequesterDecision = iota
	// RequesterAuthorized: the person still holds every required permission
	// at the job's branch.
	RequesterAuthorized
	// RequesterRevoked: the person no longer holds them (role removed,
	// suspended, removed from the organization).
	RequesterRevoked
)

// RequesterAuthority answers whether an export's requester is still
// authorised for it.
type RequesterAuthority interface {
	RequesterStillAuthorized(ctx context.Context, organizationID, requesterID, branchID string, permissions []string) (RequesterDecision, error)
}

// Service is the Section 25D export service.
type Service struct{ opts Options }

// NewService builds the service.
func NewService(opts Options) *Service {
	if opts.Now == nil {
		opts.Now = time.Now
	}
	if opts.Metrics == nil {
		opts.Metrics = observability.NewMetrics()
	}
	if opts.MaxRows <= 0 {
		opts.MaxRows = 50000
	}
	if opts.RetentionTTL <= 0 {
		opts.RetentionTTL = 7 * 24 * time.Hour
	}
	if opts.Exporters == nil {
		opts.Exporters = map[string]Exporter{}
	}
	return &Service{opts: opts}
}

// withinTx runs fn in a transaction when a pool is wired, otherwise with no
// transaction (unit tests with an in-memory store).
func (s *Service) withinTx(ctx context.Context, fn func(q database.Querier, tx pgx.Tx) error) error {
	if s.opts.Pool == nil {
		return fn(nil, nil)
	}
	return database.WithinTx(ctx, s.opts.Pool, func(tx pgx.Tx) error { return fn(tx, tx) })
}

func (s *Service) publish(ctx context.Context, tx pgx.Tx, eventType string, job models.Job, payload map[string]any) error {
	if s.opts.Events == nil || tx == nil {
		return nil
	}
	payload["exportId"] = job.ID
	payload["exportType"] = job.ExportType
	payload["status"] = job.Status
	return s.opts.Events.Publish(ctx, tx, eventType, "export", job.ID, job.Version, job.OrganizationID, job.ID, payload)
}

// createWithEvent stores a new export job and announces export.requested in
// the same transaction.
func (s *Service) createWithEvent(ctx context.Context, job models.Job) (models.Job, error) {
	var created models.Job
	err := s.withinTx(ctx, func(q database.Querier, tx pgx.Tx) error {
		var err error
		if created, err = s.opts.Repository.Create(ctx, q, job); err != nil {
			return err
		}
		return s.publish(ctx, tx, "export.requested.v1", created, map[string]any{"format": created.Format})
	})
	return created, err
}

func (s *Service) requireEnabled() error {
	if s.opts.Flags.KillSwitch {
		return errorcodes.Unavailable(errorcodes.FleetServiceUnavailable, "Exports are temporarily unavailable.")
	}
	if !s.opts.Flags.Enabled {
		return errorcodes.NotFound(errorcodes.ExportNotFound, "Exports are not available for this organization.")
	}
	return nil
}

func (s *Service) writesAllowed() error {
	if err := s.requireEnabled(); err != nil {
		return err
	}
	if !s.opts.Flags.WritesEnabled {
		return errorcodes.Unavailable(errorcodes.FleetServiceUnavailable, "Export requests are not enabled for this deployment.")
	}
	return nil
}

// RequestExportInput is the validated shape of a create-export request.
type RequestExportInput struct {
	Actor            tenant.Context
	BranchID         string
	ExportType       string
	Format           string
	Filters          map[string]any
	RequestedColumns []string
	IdempotencyKey   string
}

// RequestExport validates and queues a new export job. The job starts
// PENDING; a worker generates the file asynchronously — this call never
// blocks on dataset size.
func (s *Service) RequestExport(ctx context.Context, in RequestExportInput) (models.Job, error) {
	if err := s.writesAllowed(); err != nil {
		return models.Job{}, err
	}
	if err := in.Actor.Validate(); err != nil {
		return models.Job{}, errorcodes.Forbidden(errorcodes.ActorNotAuthorized, "Organization scope is required.")
	}
	exportType := strings.ToUpper(strings.TrimSpace(in.ExportType))
	format := strings.ToUpper(strings.TrimSpace(in.Format))
	if format == "" {
		format = models.FormatCSV
	}
	key := strings.TrimSpace(in.IdempotencyKey)

	switch {
	case !models.ValidExportType(exportType):
		return models.Job{}, errorcodes.BadRequest(errorcodes.ExportTypeInvalid, "exportType is not supported.")
	case !models.ValidFormat(format):
		return models.Job{}, errorcodes.BadRequest(errorcodes.ExportTypeInvalid, "format is not supported.")
	case key == "":
		return models.Job{}, errorcodes.BadRequest(errorcodes.ValidationFailed, "An idempotency key is required.")
	}
	if models.SystemOnlyExportType(exportType) {
		return models.Job{}, errorcodes.BadRequest(errorcodes.ExportTypeInvalid,
			"This export type is produced only by its own workflow.")
	}
	if _, registered := s.opts.Exporters[exportType]; !registered {
		return models.Job{}, errorcodes.Unavailable(errorcodes.ExportTypeInvalid,
			"This export type is recognized but not yet available in this deployment.")
	}
	if err := requireSensitiveStepUp(ctx, exportType); err != nil {
		return models.Job{}, err
	}
	// The job captures the scope that was approved now: a branch-confined
	// requester's export is pinned to one of their branches, because the
	// worker generates the file later under the job's own branch only.
	branchID, err := approvedExportBranch(in.Actor, strings.TrimSpace(in.BranchID))
	if err != nil {
		return models.Job{}, err
	}
	in.BranchID = branchID

	fingerprint := exportFingerprint(in.Actor.OrganizationID, in.BranchID, exportType, format, in.Filters, in.RequestedColumns)
	if replay, err := s.findReplay(ctx, in.Actor.OrganizationID, key, fingerprint); err != nil {
		return models.Job{}, err
	} else if replay != nil {
		return *replay, nil
	}

	job := models.Job{
		OrganizationID:     in.Actor.OrganizationID,
		BranchID:           in.BranchID,
		ExportType:         exportType,
		Format:             format,
		FilterSnapshot:     models.JSONMap(in.Filters).Clone(),
		RequestedColumns:   in.RequestedColumns,
		Status:             models.StatusPending,
		RequestFingerprint: fingerprint,
		IdempotencyKey:     key,
		CreatedBy:          in.Actor.ActorID,
	}
	created, err := s.createWithEvent(ctx, job)
	if err != nil {
		if errors.Is(err, repositories.ErrConflict) {
			return models.Job{}, errorcodes.Conflict(errorcodes.IdempotencyConflictCode,
				"An export request is already in progress.")
		}
		return models.Job{}, err
	}
	s.opts.Metrics.IncCounter("fleet_partner_exports_requested_total",
		map[string]string{"exportType": exportType}, 1)
	return created, nil
}

// RequestSystemExport queues an export on behalf of a workflow that has
// already been approved by people (a privacy EXPORT request), so no step-up
// is asked of the worker. The key makes it idempotent per workflow item.
func (s *Service) RequestSystemExport(ctx context.Context, organizationID, exportType string, filters map[string]any, key, actor string) (models.Job, error) {
	if err := s.writesAllowed(); err != nil {
		return models.Job{}, err
	}
	if !models.ValidExportType(exportType) {
		return models.Job{}, errorcodes.BadRequest(errorcodes.ExportTypeInvalid, "exportType is not supported.")
	}
	if _, registered := s.opts.Exporters[exportType]; !registered {
		return models.Job{}, errorcodes.Unavailable(errorcodes.ExportTypeInvalid,
			"This export type is recognized but not yet available in this deployment.")
	}
	fingerprint := exportFingerprint(organizationID, "", exportType, models.FormatCSV, filters, nil)
	if replay, err := s.findReplay(ctx, organizationID, key, fingerprint); err != nil {
		return models.Job{}, err
	} else if replay != nil {
		return *replay, nil
	}
	created, err := s.createWithEvent(ctx, models.Job{
		OrganizationID: organizationID, ExportType: exportType, Format: models.FormatCSV,
		FilterSnapshot: models.JSONMap(filters).Clone(), Status: models.StatusPending,
		RequestFingerprint: fingerprint, IdempotencyKey: key, CreatedBy: actor,
	})
	if err != nil {
		return models.Job{}, err
	}
	s.opts.Metrics.IncCounter("fleet_partner_exports_requested_total", map[string]string{"exportType": exportType}, 1)
	return created, nil
}

func (s *Service) findReplay(ctx context.Context, organizationID, key, fingerprint string) (*models.Job, error) {
	existing, err := s.opts.Repository.FindByIdempotencyKey(ctx, nil, organizationID, key)
	if err != nil {
		if errors.Is(err, repositories.ErrNotFound) {
			return nil, nil
		}
		return nil, err
	}
	if existing.RequestFingerprint != fingerprint {
		return nil, errorcodes.Conflict(errorcodes.IdempotencyConflictCode,
			"This idempotency key was already used for a different export request.")
	}
	return &existing, nil
}

// Get returns one export job inside the tenant scope.
func (s *Service) Get(ctx context.Context, organizationID, id string) (models.Job, error) {
	job, err := s.opts.Repository.Get(ctx, nil, organizationID, id)
	if errors.Is(err, repositories.ErrNotFound) {
		return models.Job{}, errorcodes.NotFound(errorcodes.ExportNotFound, "Export job not found.")
	}
	return job, err
}

// List returns the organization's export jobs, newest first.
func (s *Service) List(ctx context.Context, organizationID string, limit int) ([]models.Job, error) {
	if organizationID == "" {
		return nil, errorcodes.Forbidden(errorcodes.ActorNotAuthorized, "Organization scope is required.")
	}
	return s.opts.Repository.List(ctx, organizationID, limit)
}

// Cancel stops a job that has not yet completed.
func (s *Service) Cancel(ctx context.Context, organizationID, id string, expectedVersion int64) (models.Job, error) {
	if err := s.writesAllowed(); err != nil {
		return models.Job{}, err
	}
	job, err := s.opts.Repository.Cancel(ctx, nil, organizationID, id, expectedVersion)
	if errors.Is(err, repositories.ErrConflict) {
		return models.Job{}, errorcodes.Conflict(errorcodes.ExportNotCancelable,
			"This export can no longer be cancelled.")
	}
	return job, err
}

// Replay moves a DEAD_LETTER job back to PENDING for another attempt.
func (s *Service) Replay(ctx context.Context, organizationID, id string) error {
	if err := s.writesAllowed(); err != nil {
		return err
	}
	// Replaying regenerates the dataset, so a sensitive category needs the
	// same step-up as requesting it. An unknown id keeps its existing
	// refusal from the repository below.
	if job, err := s.opts.Repository.Get(ctx, nil, organizationID, id); err == nil {
		if err := requireSensitiveStepUp(ctx, job.ExportType); err != nil {
			return err
		}
	} else if !errors.Is(err, repositories.ErrNotFound) {
		return err
	}
	err := s.opts.Repository.Replay(ctx, organizationID, id)
	if errors.Is(err, repositories.ErrConflict) {
		return errorcodes.Conflict(errorcodes.ExportNotReplayable,
			"Only a dead-lettered export can be replayed.")
	}
	return err
}

// RequestDownloadURL re-authorizes access to a completed export's file. The
// grant is short-lived and never persisted, matching the documents contract.
func (s *Service) RequestDownloadURL(ctx context.Context, t tenant.Context, id string) (DownloadGrant, error) {
	if err := s.requireEnabled(); err != nil {
		return DownloadGrant{}, err
	}
	job, err := s.Get(ctx, t.OrganizationID, id)
	if err != nil {
		return DownloadGrant{}, err
	}
	if err := requireSensitiveStepUp(ctx, job.ExportType); err != nil {
		return DownloadGrant{}, err
	}
	if !job.Downloadable(s.opts.Now()) {
		return DownloadGrant{}, s.downloadRefusal(job)
	}
	if s.opts.Media == nil {
		return DownloadGrant{}, errorcodes.Unavailable(errorcodes.MediaAuthorityUnavailable,
			"The export service is temporarily unavailable. Please try again.")
	}
	grant, err := s.opts.Media.AuthorizeDownload(ctx, t, job.MediaFileID)
	if err != nil {
		return DownloadGrant{}, err
	}
	s.opts.Metrics.IncCounter("fleet_partner_export_downloads_total",
		map[string]string{"exportType": job.ExportType}, 1)
	return grant, nil
}

// requireSensitiveStepUp demands a fresh step-up grant before a sensitive
// export category is generated or released. The proof comes from the request
// context (internal/middleware.RequireStepUp); a call without one is refused.
func requireSensitiveStepUp(ctx context.Context, exportType string) error {
	if !models.SensitiveExportType(exportType) {
		return nil
	}
	return stepup.Require(ctx, stepup.ActionSensitiveExport)
}

// approvedExportBranch pins the job to the requester's approved branch
// scope. An organization-wide requester keeps the branch they asked for
// (empty = whole organization). A branch-confined requester must export one
// of their own branches; with exactly one, an empty request means that one.
func approvedExportBranch(actor tenant.Context, requested string) (string, error) {
	if len(actor.PermittedBranchIDs) == 0 {
		return requested, nil
	}
	if requested == "" {
		if len(actor.PermittedBranchIDs) == 1 {
			return actor.PermittedBranchIDs[0], nil
		}
		return "", errorcodes.BadRequest(errorcodes.ValidationFailed,
			"branchId is required: you can export only the branches you are assigned to.")
	}
	if !actor.BranchPermitted(requested) {
		return "", errorcodes.Forbidden(errorcodes.ActorNotAuthorized,
			"You cannot export another branch's data.")
	}
	return requested, nil
}

func (s *Service) downloadRefusal(job models.Job) error {
	switch job.Status {
	case models.StatusExpired:
		return errorcodes.Forbidden(errorcodes.ExportExpiredCode, "This export has expired.")
	case models.StatusCancelled:
		return errorcodes.Forbidden(errorcodes.ExportCancelledCode, "This export was cancelled.")
	case models.StatusFailed, models.StatusDeadLetter:
		return errorcodes.Forbidden(errorcodes.ExportFailedCode, "This export failed to generate.")
	case models.StatusPending, models.StatusRunning:
		return errorcodes.Conflict(errorcodes.ExportNotReady, "This export is still being generated.")
	default:
		return errorcodes.Forbidden(errorcodes.ExportNotReady, "This export cannot be downloaded.")
	}
}

// exportFingerprint hashes the meaningful inputs of an export request so a
// reused idempotency key describing a different request is refused rather
// than silently replayed.
func exportFingerprint(organizationID, branchID, exportType, format string,
	filters map[string]any, columns []string) string {
	hasher := sha256.New()
	parts := []string{organizationID, branchID, exportType, format}
	if raw, err := json.Marshal(sortedFilters(filters)); err == nil {
		parts = append(parts, string(raw))
	}
	sortedColumns := append([]string(nil), columns...)
	sort.Strings(sortedColumns)
	parts = append(parts, strings.Join(sortedColumns, "|"))
	for _, part := range parts {
		_, _ = hasher.Write([]byte(part))
		_, _ = hasher.Write([]byte{0})
	}
	return hex.EncodeToString(hasher.Sum(nil))
}

// sortedFilters produces a deterministic representation of the filter map so
// two logically identical requests hash the same way regardless of Go's
// randomized map iteration order.
func sortedFilters(filters map[string]any) []string {
	keys := make([]string, 0, len(filters))
	for k := range filters {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]string, 0, len(keys))
	for _, k := range keys {
		out = append(out, fmt.Sprintf("%s=%v", k, filters[k]))
	}
	return out
}

// buildCSV renders a header and rows to CSV bytes.
func buildCSV(columns []string, rows [][]string) ([]byte, error) {
	var buf bytes.Buffer
	writer := csv.NewWriter(&buf)
	if err := writer.Write(columns); err != nil {
		return nil, err
	}
	for _, row := range rows {
		if err := writer.Write(row); err != nil {
			return nil, err
		}
	}
	writer.Flush()
	if err := writer.Error(); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}
