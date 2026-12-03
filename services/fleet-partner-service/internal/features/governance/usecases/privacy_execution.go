package usecases

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// PrivacyExportRequester queues the short-lived PRIVACY_SUBJECT export of
// one approved privacy EXPORT request (idempotent per request).
type PrivacyExportRequester interface {
	RequestSubjectExport(ctx context.Context, organizationID, privacyRequestID, subjectType, subjectReference string) (exportJobID string, err error)
}

// RestrictedNoteLocation is the field-encryption location of restricted notes.
const RestrictedNoteLocation = "fleet_partner_workforce_restricted_notes.note_sealed"

const (
	privacyWorkerActor      = "privacy-worker"
	privacyMaxAttempts      = 5
	privacyExecutionLease   = 5 * time.Minute
	defaultErasureBatchSize = 200
)

// PrivacyPassResult reports one worker pass.
type PrivacyPassResult struct {
	Claimed, Completed, Requeued, Failed, Blocked int
}

func systemTenant(organizationID, correlationID string) tenant.Context {
	return tenant.Context{OrganizationID: organizationID, ActorType: tenant.ActorTypeSystem, ActorID: privacyWorkerActor, CorrelationID: correlationID}
}

// RunPrivacyExecutionPass executes approved EXPORT and ERASURE requests
// (PRIVACY_ERASURE_WORKER_ENABLED). Each request is leased, so a crashed
// worker's request is picked up again once the lease lapses; an erasure is
// bounded per pass and resumes where it stopped.
func (s *Service) RunPrivacyExecutionPass(ctx context.Context, batch int) (PrivacyPassResult, error) {
	var result PrivacyPassResult
	if !s.o.Flags.PrivacyErasureWorker || s.o.Flags.KillSwitch {
		return result, nil
	}
	if batch <= 0 {
		batch = defaultErasureBatchSize
	}
	claimed, err := s.o.Store.ClaimPrivacyExecutions(ctx, privacyExecutionLease, 10)
	if err != nil {
		return result, err
	}
	result.Claimed = len(claimed)
	for _, req := range claimed {
		var outcome string
		var execErr error
		switch req.RequestType {
		case "EXPORT":
			outcome, execErr = s.executeExport(ctx, req)
		case "ERASURE":
			outcome, execErr = s.executeErasure(ctx, req, batch)
		default:
			outcome, execErr = "", errors.New("request_type_not_executable")
		}
		if execErr != nil {
			if s.failOrRetry(ctx, req, execErr) {
				result.Failed++
			} else {
				result.Requeued++
			}
			continue
		}
		switch outcome {
		case "completed":
			result.Completed++
		case "blocked":
			result.Blocked++
		default:
			result.Requeued++
		}
	}
	return result, nil
}

// failOrRetry requeues with backoff, or records a final failure (and its
// event) once attempts are exhausted. It reports whether the failure is final.
func (s *Service) failOrRetry(ctx context.Context, req models.ClaimedPrivacyRequest, cause error) bool {
	code := safeExecutionCode(cause)
	final := req.Attempts >= privacyMaxAttempts || isPermanentExecutionError(cause)
	if !final {
		_ = s.o.Store.RequeueExecution(ctx, req.OrganizationID, req.ID, code, s.o.Now().Add(time.Duration(req.Attempts)*30*time.Second))
		return false
	}
	t := systemTenant(req.OrganizationID, req.ID)
	_ = s.o.Store.WithinTx(ctx, func(tx pgx.Tx) error {
		v, err := s.o.Store.FailExecution(ctx, tx, req.OrganizationID, req.ID, code)
		if err != nil {
			return err
		}
		entry := audit.EntryFromTenant(t, "privacy_request.execution_failed", "privacy_request", req.ID)
		entry.Outcome = audit.OutcomeFailed
		entry.Reason = code
		if err := s.audit.Record(ctx, tx, entry); err != nil {
			return err
		}
		if s.o.Events == nil {
			return nil
		}
		return s.o.Events.Publish(ctx, tx, "privacy_request.execution_failed.v1", "privacy_request", req.ID, v, req.OrganizationID, req.ID,
			map[string]any{"privacyRequestId": req.ID, "requestType": req.RequestType, "errorCode": code, "attempts": req.Attempts})
	})
	return true
}

// permanentExecutionError is a failure retrying cannot fix.
type permanentExecutionError struct{ code string }

func (e permanentExecutionError) Error() string { return e.code }

func isPermanentExecutionError(err error) bool {
	var p permanentExecutionError
	return errors.As(err, &p)
}

func safeExecutionCode(err error) string {
	var p permanentExecutionError
	if errors.As(err, &p) {
		return p.code
	}
	if appErr := apperrors.From(err); appErr.Status < http.StatusInternalServerError {
		return string(appErr.Code)
	}
	return "execution_error"
}

func (s *Service) executeExport(ctx context.Context, req models.ClaimedPrivacyRequest) (string, error) {
	if s.o.PrivacyExports == nil {
		return "", permanentExecutionError{"exports_unavailable"}
	}
	exportJobID, err := s.o.PrivacyExports.RequestSubjectExport(ctx, req.OrganizationID, req.ID, req.SubjectType, req.SubjectReference)
	if err != nil {
		return "", err
	}
	rows, err := s.CollectSubjectData(ctx, req.OrganizationID, req.SubjectType, req.SubjectReference, 50000)
	if err != nil {
		return "", err
	}
	categories := map[string]int{}
	for _, row := range rows {
		categories[row.Category]++
	}
	report, _ := json.Marshal(map[string]any{
		"requestType": "EXPORT", "exportJobId": exportJobID, "recordsIncluded": len(rows), "categories": categories,
		"exportExpiresWithinHours": 24, "generatedAt": s.o.Now().UTC().Format(time.RFC3339), "generatedBy": privacyWorkerActor,
	})
	return "completed", s.completeExecution(ctx, req, report, exportJobID)
}

func (s *Service) completeExecution(ctx context.Context, req models.ClaimedPrivacyRequest, report []byte, exportJobID string) error {
	t := systemTenant(req.OrganizationID, req.ID)
	return s.o.Store.WithinTx(ctx, func(tx pgx.Tx) error {
		v, err := s.o.Store.CompleteExecution(ctx, tx, req.OrganizationID, req.ID, report, exportJobID)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil // already completed or no longer approved
		}
		if err != nil {
			return err
		}
		if err := s.o.Store.InsertPrivacyHistory(ctx, tx, req.OrganizationID, req.ID, "APPROVED", "COMPLETED", privacyWorkerActor, "executed"); err != nil {
			return err
		}
		return s.record(ctx, tx, t, "privacy_request.completed.v1", req.ID, v,
			map[string]any{"privacyRequestId": req.ID, "status": "COMPLETED", "requestType": req.RequestType, "completionSource": "EXECUTION", "exportJobId": exportJobID})
	})
}

func (s *Service) executeErasure(ctx context.Context, req models.ClaimedPrivacyRequest, batch int) (string, error) {
	t := systemTenant(req.OrganizationID, req.ID)
	outcome := ""
	err := s.o.Store.WithinTx(ctx, func(tx pgx.Tx) error {
		holds, err := s.o.Store.ActiveHolds(ctx, tx, req.OrganizationID, models.HoldScopeFor(req.SubjectType), req.SubjectReference)
		if err != nil {
			return err
		}
		if len(holds) > 0 {
			v, err := s.o.Store.UpdatePrivacyRequest(ctx, tx, req.OrganizationID, req.ID, "BLOCKED_BY_LEGAL_HOLD", privacyWorkerActor, "legal hold found at execution", holds, nil)
			if err != nil {
				return err
			}
			if err := s.o.Store.InsertPrivacyHistory(ctx, tx, req.OrganizationID, req.ID, "APPROVED", "BLOCKED_BY_LEGAL_HOLD", privacyWorkerActor, "legal hold found at execution"); err != nil {
				return err
			}
			outcome = "blocked"
			return s.record(ctx, tx, t, "privacy_request.blocked_by_legal_hold.v1", req.ID, v,
				map[string]any{"privacyRequestId": req.ID, "status": "BLOCKED_BY_LEGAL_HOLD", "blockingHoldCount": len(holds)})
		}
		active, err := s.o.Store.SubjectActive(ctx, tx, req.OrganizationID, req.SubjectType, req.SubjectReference)
		if err != nil {
			return err
		}
		if active {
			return permanentExecutionError{"subject_relationship_active"}
		}
		more := false
		var actions []models.ErasureAction
		for _, target := range models.TargetsFor(req.SubjectType) {
			if models.ErasureProtectedClasses[target.RetentionClass] {
				continue
			}
			erased, err := s.o.Store.EraseTarget(ctx, tx, req.OrganizationID, target, req.SubjectReference, batch)
			if err != nil {
				return err
			}
			if len(erased) >= batch {
				more = true
			}
			for _, id := range erased {
				for _, f := range target.Erase {
					actions = append(actions, models.ErasureAction{Table: target.Table, Field: f.Field, RecordID: id, RetentionClass: target.RetentionClass, Action: "ANONYMIZED", Reason: "privacy erasure"})
				}
			}
		}
		if req.SubjectType == "PROVIDER" {
			erased, err := s.o.Store.EraseMedicalNotes(ctx, tx, req.OrganizationID, req.SubjectReference, "privacy erasure "+req.ID, batch)
			if err != nil {
				return err
			}
			if len(erased) >= batch {
				more = true
			}
			for _, id := range erased {
				actions = append(actions, models.ErasureAction{Table: "fleet_partner_workforce_restricted_notes", Field: "note_sealed", RecordID: id, RetentionClass: "PROVIDER_RECORD", Action: "ANONYMIZED", Reason: "medical note erased"})
			}
			if !more {
				safety, err := s.o.Store.SafetyNoteIDs(ctx, tx, req.OrganizationID, req.SubjectReference)
				if err != nil {
					return err
				}
				for _, id := range safety {
					actions = append(actions, models.ErasureAction{Table: "fleet_partner_workforce_restricted_notes", Field: "note_sealed", RecordID: id, RetentionClass: "SAFETY_EVIDENCE", Action: "RETAINED", Reason: "safety evidence is retained"})
				}
			}
		}
		if err := s.o.Store.InsertErasureActions(ctx, tx, req.OrganizationID, req.ID, actions); err != nil {
			return err
		}
		if more {
			outcome = "requeued"
		}
		return nil
	})
	if err != nil {
		return "", err
	}
	if outcome == "blocked" {
		return outcome, nil
	}
	if outcome == "requeued" {
		return outcome, s.o.Store.RequeueExecution(ctx, req.OrganizationID, req.ID, "", s.o.Now())
	}
	counts, err := s.o.Store.ErasureActionCounts(ctx, nil, req.OrganizationID, req.ID)
	if err != nil {
		return "", err
	}
	report, _ := json.Marshal(map[string]any{
		"requestType": "ERASURE", "subjectType": req.SubjectType,
		"anonymized": counts["ANONYMIZED"], "retained": counts["RETAINED"],
		"retainedByPolicy": models.RetainedRecordCategories, "legalHoldsChecked": true,
		"generatedAt": s.o.Now().UTC().Format(time.RFC3339), "generatedBy": privacyWorkerActor,
	})
	return "completed", s.completeExecution(ctx, req, report, "")
}

// CollectSubjectData returns every organization-held field of a privacy
// subject, including decrypted restricted notes. It backs the
// PRIVACY_SUBJECT export dataset.
func (s *Service) CollectSubjectData(ctx context.Context, organizationID, subjectType, reference string, max int) ([]models.SubjectDataRow, error) {
	rows, err := s.o.Store.CollectSubjectData(ctx, organizationID, subjectType, reference, max)
	if err != nil {
		return nil, err
	}
	if subjectType != "PROVIDER" {
		return rows, nil
	}
	notes, err := s.o.Store.ListRestrictedNotes(ctx, nil, organizationID, reference)
	if err != nil {
		return nil, err
	}
	for _, n := range notes {
		value := "[erased]"
		if n.Sealed != "" {
			plain, _, err := fieldcrypto.Default().Open(ctx, RestrictedNoteLocation, []byte(n.Sealed))
			if err != nil {
				return nil, err
			}
			value = string(plain)
		}
		rows = append(rows, models.SubjectDataRow{Category: "restricted_note_" + strings.ToLower(n.Category), RecordID: n.ID, Field: "note", Value: value})
	}
	if len(rows) > max {
		rows = rows[:max]
	}
	return rows, nil
}

// RestrictedNoteInput records a restricted-tier note.
type RestrictedNoteInput struct {
	Category string `json:"category"`
	Note     string `json:"note"`
}

// RestrictedNoteView is a restricted note as an authorized reader sees it.
type RestrictedNoteView struct {
	ID           string     `json:"id"`
	MembershipID string     `json:"membershipId"`
	Category     string     `json:"category"`
	Note         string     `json:"note,omitempty"`
	Erased       bool       `json:"erased"`
	CreatedBy    string     `json:"createdBy"`
	CreatedAt    time.Time  `json:"createdAt"`
	ErasedAt     *time.Time `json:"erasedAt,omitempty"`
}

// AddRestrictedNote stores a medical or safety note about a provider. The
// text is sealed with field encryption; without a configured key nothing is
// stored, because this data must never sit in the database in clear.
func (s *Service) AddRestrictedNote(ctx context.Context, t tenant.Context, membershipID string, in RestrictedNoteInput) (RestrictedNoteView, error) {
	in.Category = strings.ToUpper(strings.TrimSpace(in.Category))
	in.Note = strings.TrimSpace(in.Note)
	if (in.Category != "MEDICAL" && in.Category != "SAFETY") || in.Note == "" || len(in.Note) > 4000 {
		return RestrictedNoteView{}, apperrors.Validation("category (MEDICAL or SAFETY) and a note of up to 4000 characters are required.", nil)
	}
	envelope := fieldcrypto.Default()
	if envelope == nil {
		return RestrictedNoteView{}, apperrors.Unavailable("Restricted notes need field encryption, which is not configured.", nil)
	}
	sealed, err := envelope.Seal(ctx, RestrictedNoteLocation, []byte(in.Note))
	if err != nil {
		return RestrictedNoteView{}, err
	}
	var note repositories.RestrictedNote
	err = s.o.Store.WithinTx(ctx, func(tx pgx.Tx) error {
		var ok bool
		note, ok, err = s.o.Store.InsertRestrictedNote(ctx, tx, t.OrganizationID, membershipID, in.Category, string(sealed), t.ActorID)
		if err != nil {
			return err
		}
		if !ok {
			return apperrors.NotFound("Resource not found.", nil)
		}
		entry := audit.EntryFromTenant(t, "restricted_note.created", "restricted_note", note.ID)
		entry.NewValues = map[string]any{"membershipId": membershipID, "category": in.Category}
		if err := s.audit.Record(ctx, tx, entry); err != nil {
			return err
		}
		if s.o.Events == nil {
			return nil
		}
		return s.o.Events.Publish(ctx, tx, "workforce.restricted_note.recorded.v1", "restricted_note", note.ID, 1, t.OrganizationID, t.CorrelationID,
			map[string]any{"restrictedNoteId": note.ID, "membershipId": membershipID, "category": in.Category})
	})
	if err != nil {
		return RestrictedNoteView{}, err
	}
	return RestrictedNoteView{ID: note.ID, MembershipID: membershipID, Category: in.Category, Note: in.Note, CreatedBy: t.ActorID, CreatedAt: note.CreatedAt}, nil
}

// ListRestrictedNotes returns a provider's restricted notes, decrypted. Every
// read is audited (spec 64.3), so access to the restricted tier is always
// traceable to a person.
func (s *Service) ListRestrictedNotes(ctx context.Context, t tenant.Context, membershipID string) ([]RestrictedNoteView, error) {
	notes, err := s.o.Store.ListRestrictedNotes(ctx, nil, t.OrganizationID, membershipID)
	if err != nil {
		return nil, err
	}
	out := make([]RestrictedNoteView, 0, len(notes))
	for _, n := range notes {
		v := RestrictedNoteView{ID: n.ID, MembershipID: n.MembershipID, Category: n.Category, CreatedBy: n.CreatedBy, CreatedAt: n.CreatedAt, ErasedAt: n.ErasedAt, Erased: n.ErasedAt != nil}
		if n.Sealed != "" {
			plain, _, err := fieldcrypto.Default().Open(ctx, RestrictedNoteLocation, []byte(n.Sealed))
			if err != nil {
				return nil, apperrors.Unavailable("Restricted notes cannot be decrypted with the configured keys.", err)
			}
			v.Note = string(plain)
		}
		out = append(out, v)
	}
	entry := audit.EntryFromTenant(t, "restricted_note.read", "provider_membership", membershipID)
	entry.NewValues = map[string]any{"notesReturned": len(out)}
	if err := s.o.Store.WithinTx(ctx, func(tx pgx.Tx) error { return s.audit.Record(ctx, tx, entry) }); err != nil {
		return nil, err
	}
	return out, nil
}
