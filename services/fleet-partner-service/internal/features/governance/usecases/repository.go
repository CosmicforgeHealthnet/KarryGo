package usecases

import (
	"context"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/repositories"
)

// Repository is the persistence the governance use cases depend on;
// *repositories.Repository implements it.
type Repository interface {
	WithinTx(ctx context.Context, f func(pgx.Tx) error) error
	SecurityEvents(ctx context.Context, organizationID string, f models.SecurityEventFilter) ([]map[string]any, error)
	InsertPrivacyRequest(ctx context.Context, q database.Querier, id, organizationID string, in models.PrivacyRequestInput, actor string, due time.Time) (bool, error)
	OpenPrivacyRequest(ctx context.Context, q database.Querier, organizationID string, in models.PrivacyRequestInput) (string, error)
	GetPrivacyRequest(ctx context.Context, organizationID, id string) (map[string]any, error)
	ListPrivacyRequests(ctx context.Context, organizationID string) ([]map[string]any, error)
	LockPrivacyRequest(ctx context.Context, q database.Querier, organizationID, id string) (models.PrivacyState, error)
	ActiveHolds(ctx context.Context, q database.Querier, organizationID, scopeType, reference string) ([]string, error)
	UpdatePrivacyRequest(ctx context.Context, q database.Querier, organizationID, id, status, actor, reason string, holds []string, report json.RawMessage) (int64, error)
	InsertPrivacyHistory(ctx context.Context, q database.Querier, organizationID, id, previous, next, actor, note string) error

	// W5 privacy execution and restricted notes.
	QueuePrivacyExecution(ctx context.Context, q database.Querier, organizationID, id string) error
	ClaimPrivacyExecutions(ctx context.Context, lease time.Duration, limit int) ([]models.ClaimedPrivacyRequest, error)
	SubjectActive(ctx context.Context, q database.Querier, organizationID, subjectType, reference string) (bool, error)
	CollectSubjectData(ctx context.Context, organizationID, subjectType, reference string, max int) ([]models.SubjectDataRow, error)
	EraseTarget(ctx context.Context, tx pgx.Tx, organizationID string, t models.PrivacyTarget, reference string, limit int) ([]string, error)
	InsertErasureActions(ctx context.Context, tx pgx.Tx, organizationID, requestID string, actions []models.ErasureAction) error
	ErasureActionCounts(ctx context.Context, q database.Querier, organizationID, requestID string) (map[string]map[string]int, error)
	CompleteExecution(ctx context.Context, tx pgx.Tx, organizationID, id string, report []byte, exportJobID string) (int64, error)
	RequeueExecution(ctx context.Context, organizationID, id, errorCode string, retryAt time.Time) error
	FailExecution(ctx context.Context, tx pgx.Tx, organizationID, id, errorCode string) (int64, error)
	InsertRestrictedNote(ctx context.Context, q database.Querier, organizationID, membershipID, category, sealed, actor string) (repositories.RestrictedNote, bool, error)
	ListRestrictedNotes(ctx context.Context, q database.Querier, organizationID, membershipID string) ([]repositories.RestrictedNote, error)
	EraseMedicalNotes(ctx context.Context, tx pgx.Tx, organizationID, membershipID, reason string, limit int) ([]string, error)
	SafetyNoteIDs(ctx context.Context, q database.Querier, organizationID, membershipID string) ([]string, error)
	DepartedMemberships(ctx context.Context, floor time.Time, limit int) ([]repositories.DepartedMembership, error)
	MarkMinimised(ctx context.Context, tx pgx.Tx, organizationID, membershipID string) (bool, error)
}

var _ Repository = (*repositories.Repository)(nil)
