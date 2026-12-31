// Package providers is the provider and vehicle verification intake (C6).
//
// Dispatch riders, taxi drivers, truck providers and their vehicles are
// verified here, in the same place as companies and vendors, so HQ decides
// them all in one verification section. A source service opens a case through
// the signed intake; HQ decides it through the admin bridge (Executor in
// admincommands); the decision is queued in the same transaction for durable
// signed delivery back to the source, which applies it through its own state
// machine. Verification never writes another service's state.
package providers

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	vi "cosmicforge/logistics/shared/go/verificationintake"
)

// CallbackEventType names provider decision rows in verification_outbox.
const CallbackEventType = "provider.verification.decided.v1"

var (
	ErrCaseNotFound      = errors.New("provider verification case not found")
	ErrVersionConflict   = errors.New("provider verification case version conflict")
	ErrFingerprint       = errors.New("idempotency key reused with different content")
	ErrReasonRequired    = errors.New("reason code required")
	ErrIllegalTransition = vi.ErrIllegalTransition
)

// Case is one provider/vehicle case.
type Case struct {
	ID             string     `json:"case_id"`
	Product        string     `json:"product"`
	SourceService  string     `json:"source_service"`
	SubjectType    string     `json:"subject_type"`
	SubjectID      string     `json:"subject_id"`
	OrganizationID string     `json:"organization_id,omitempty"`
	SubmissionRef  string     `json:"submission_ref"`
	Status         string     `json:"status"`
	SourceVersion  int64      `json:"source_version"`
	ReasonCode     string     `json:"reason_code,omitempty"`
	DecidedAt      *time.Time `json:"decided_at,omitempty"`
	SubmittedAt    time.Time  `json:"submitted_at"`
	UpdatedAt      time.Time  `json:"updated_at"`
}

const caseColumns = `id::text,product,source_service,subject_type,subject_id,COALESCE(organization_id,''),submission_ref,status,source_version,COALESCE(reason_code,''),decided_at,submitted_at,updated_at`

func scanCase(row pgx.Row) (Case, error) {
	var c Case
	err := row.Scan(&c.ID, &c.Product, &c.SourceService, &c.SubjectType, &c.SubjectID, &c.OrganizationID, &c.SubmissionRef, &c.Status, &c.SourceVersion, &c.ReasonCode, &c.DecidedAt, &c.SubmittedAt, &c.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return c, ErrCaseNotFound
	}
	return c, err
}

// Intake opens a case, or returns the existing one for the same idempotency
// key. A source may only submit its own subject types (checked by the caller
// against the authenticated service name). An older open case for the same
// subject is superseded: HQ always reviews the newest submission.
func Intake(ctx context.Context, db *pgxpool.Pool, req vi.IntakeRequest) (Case, bool, error) {
	if err := req.Validate(); err != nil {
		return Case{}, false, err
	}
	fingerprint := req.Fingerprint()
	var out Case
	replayed := false
	err := pgx.BeginFunc(ctx, db, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1,0))`, "provider-case:"+req.SourceService+":"+req.SubjectType+":"+req.SubjectID); err != nil {
			return err
		}
		var existingFingerprint string
		existing, err := scanCase(tx.QueryRow(ctx, `SELECT `+caseColumns+` FROM provider_verification_cases WHERE idempotency_key=$1`, req.IdempotencyKey))
		if err == nil {
			if err = tx.QueryRow(ctx, `SELECT request_fingerprint FROM provider_verification_cases WHERE id=$1::uuid`, existing.ID).Scan(&existingFingerprint); err != nil {
				return err
			}
			if existingFingerprint != fingerprint {
				return ErrFingerprint
			}
			out, replayed = existing, true
			return nil
		}
		if !errors.Is(err, ErrCaseNotFound) {
			return err
		}
		// Supersede older open submissions for the same subject.
		rows, err := tx.Query(ctx, `UPDATE provider_verification_cases SET status='SUPERSEDED', source_version=source_version+1, updated_at=now()
			WHERE source_service=$1 AND subject_type=$2 AND subject_id=$3 AND status IN ('PENDING_REVIEW','MORE_INFO_REQUIRED')
			RETURNING id::text, source_version`, req.SourceService, req.SubjectType, req.SubjectID)
		if err != nil {
			return err
		}
		type superseded struct {
			id      string
			version int64
		}
		var olds []superseded
		for rows.Next() {
			var s superseded
			if err = rows.Scan(&s.id, &s.version); err != nil {
				rows.Close()
				return err
			}
			olds = append(olds, s)
		}
		rows.Close()
		for _, s := range olds {
			if _, err = tx.Exec(ctx, `INSERT INTO provider_verification_case_history(case_id,source_version,decision,status,decided_by) VALUES($1::uuid,$2,'SUPERSEDE','SUPERSEDED','system:newer-submission')`, s.id, s.version); err != nil {
				return err
			}
		}
		out, err = scanCase(tx.QueryRow(ctx, `INSERT INTO provider_verification_cases(source_service,subject_type,subject_id,organization_id,submission_ref,idempotency_key,request_fingerprint,submitted_at,applicant,owner_id)
			VALUES($1,$2,$3,NULLIF($4,''),$5,$6,$7,$8,$9,NULLIF($10,'')) RETURNING `+caseColumns,
			req.SourceService, req.SubjectType, req.SubjectID, req.OrganizationID, req.SubmissionRef, req.IdempotencyKey, fingerprint, req.SubmittedAt.UTC(), vi.ApplicantJSON(req.Applicant), req.OwnerID))
		if err != nil {
			return err
		}
		for i, d := range req.Documents {
			if _, err = tx.Exec(ctx, `INSERT INTO provider_verification_case_documents(case_id,ordinal,document_kind,media_object_id,document_url,content_type) VALUES($1::uuid,$2,$3,NULLIF($4,''),NULLIF($5,''),NULLIF($6,''))`,
				out.ID, i+1, d.Kind, d.MediaObjectID, d.URL, d.ContentType); err != nil {
				return err
			}
		}
		if _, err = tx.Exec(ctx, `INSERT INTO provider_verification_case_history(case_id,source_version,decision,status,decided_by) VALUES($1::uuid,1,'SUBMITTED','PENDING_REVIEW',$2)`, out.ID, "service:"+req.SourceService); err != nil {
			return err
		}
		return upsertStanding(ctx, tx, out, "PENDING", "")
	})
	return out, replayed, err
}

// Get reads one case.
func Get(ctx context.Context, q interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}, id string) (Case, error) {
	return scanCase(q.QueryRow(ctx, `SELECT `+caseColumns+` FROM provider_verification_cases WHERE id::text=$1`, id))
}

// DecisionInput is one HQ decision.
type DecisionInput struct {
	CaseID          string
	Decision        string
	ReasonCode      string
	ExpectedVersion int64
	DecidedBy       string
	OperationRef    string
	Now             time.Time
}

// DecisionResult is the before and after of a decision.
type DecisionResult struct {
	Prior, Current Case
}

// ApplyDecision applies one decision inside the caller's transaction: it
// locks the case, fences on its version, applies the state machine, appends
// history and queues the signed callback to the source service.
func ApplyDecision(ctx context.Context, tx pgx.Tx, in DecisionInput) (DecisionResult, error) {
	var out DecisionResult
	if strings.TrimSpace(in.DecidedBy) == "" || strings.TrimSpace(in.OperationRef) == "" {
		return out, errors.New("decision must name its decider and operation")
	}
	if in.Decision != vi.DecisionApprove && strings.TrimSpace(in.ReasonCode) == "" {
		return out, ErrReasonRequired
	}
	if in.Now.IsZero() {
		in.Now = time.Now().UTC()
	}
	prior, err := scanCase(tx.QueryRow(ctx, `SELECT `+caseColumns+` FROM provider_verification_cases WHERE id::text=$1 FOR UPDATE`, in.CaseID))
	if err != nil {
		return out, err
	}
	out.Prior = prior
	if prior.SourceVersion != in.ExpectedVersion {
		return out, ErrVersionConflict
	}
	next, err := vi.NextStatus(prior.Status, in.Decision)
	if err != nil {
		return out, err
	}
	reason := in.ReasonCode
	if in.Decision == vi.DecisionApprove {
		reason = ""
	}
	current, err := scanCase(tx.QueryRow(ctx, `UPDATE provider_verification_cases SET status=$2, source_version=source_version+1, reason_code=NULLIF($3,''), decided_at=$4, updated_at=$4
		WHERE id=$1::uuid AND source_version=$5 RETURNING `+caseColumns, prior.ID, next, reason, in.Now, in.ExpectedVersion))
	if errors.Is(err, ErrCaseNotFound) {
		return out, ErrVersionConflict
	}
	if err != nil {
		return out, err
	}
	out.Current = current
	if _, err = tx.Exec(ctx, `INSERT INTO provider_verification_case_history(case_id,source_version,decision,status,reason_code,decided_by,operation_ref) VALUES($1::uuid,$2,$3,$4,NULLIF($5,''),$6,$7)`,
		current.ID, current.SourceVersion, in.Decision, current.Status, reason, in.DecidedBy, in.OperationRef); err != nil {
		return out, err
	}
	standing := map[string]string{vi.StatusVerified: "VERIFIED", vi.StatusRejected: "REJECTED", vi.StatusSuspended: "SUSPENDED", vi.StatusMoreInfoRequired: "PENDING"}[current.Status]
	if err = upsertStanding(ctx, tx, current, standing, reason); err != nil {
		return out, err
	}
	event := vi.DecisionEvent{ContractVersion: vi.DecisionContract, CaseID: current.ID, Product: current.Product, SourceService: current.SourceService,
		SubjectType: current.SubjectType, SubjectID: current.SubjectID, OrganizationID: current.OrganizationID, SubmissionRef: current.SubmissionRef,
		Decision: in.Decision, Status: current.Status, ReasonCode: reason, SourceVersion: current.SourceVersion, DecidedAt: in.Now.UTC()}
	payload, err := json.Marshal(event)
	if err != nil {
		return out, err
	}
	_, err = tx.Exec(ctx, `INSERT INTO verification_outbox(aggregate_id,event_type,event_version,payload,delivery_target) VALUES($1,$2,$3,$4,$5)`,
		current.ID, CallbackEventType, current.SourceVersion, payload, current.SourceService)
	return out, err
}

// upsertStanding keeps the per-authority provider standing (read by asset
// certification) in step with provider cases. Vehicles have no provider
// standing of their own.
func upsertStanding(ctx context.Context, tx pgx.Tx, c Case, status, reason string) error {
	if c.SubjectType == vi.SubjectVehicle || status == "" {
		return nil
	}
	authority := map[string]string{vi.SourceTaxi: "TAXI", vi.SourceDispatch: "DISPATCH", vi.SourceHauling: "HAULING"}[c.SourceService]
	_, err := tx.Exec(ctx, `INSERT INTO provider_verification_records(authority,provider_id,status,reason_code,effective_at,correlation_id)
		VALUES($1,$2,$3,$4,CASE WHEN $3='VERIFIED' THEN now() END,$5)
		ON CONFLICT (authority,provider_id) DO UPDATE SET status=EXCLUDED.status, reason_code=EXCLUDED.reason_code,
		 effective_at=COALESCE(EXCLUDED.effective_at, provider_verification_records.effective_at),
		 source_version=provider_verification_records.source_version+1, correlation_id=EXCLUDED.correlation_id, updated_at=now()`,
		authority, c.SubjectID, status, reason, "provider-case:"+c.ID)
	return err
}
