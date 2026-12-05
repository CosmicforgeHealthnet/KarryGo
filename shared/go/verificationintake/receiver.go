package verificationintake

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/shared/go/serviceauth"
)

// Applier applies one decision through the owning service's own state
// machine, inside the receiver's transaction.
type Applier interface {
	ApplyVerificationDecision(ctx context.Context, tx pgx.Tx, event DecisionEvent) error
}

// ApplierFunc adapts a function.
type ApplierFunc func(context.Context, pgx.Tx, DecisionEvent) error

func (f ApplierFunc) ApplyVerificationDecision(ctx context.Context, tx pgx.Tx, e DecisionEvent) error {
	return f(ctx, tx, e)
}

// ErrSubjectNotFound is returned by an Applier whose subject does not exist.
var ErrSubjectNotFound = errors.New("verificationintake: subject not found")

// Outcomes recorded in the decision inbox.
const (
	OutcomeApplied         = "APPLIED"
	OutcomeStale           = "STALE"
	OutcomeSubjectNotFound = "SUBJECT_NOT_FOUND"
)

// Receiver accepts signed decision callbacks for one source service.
type Receiver struct {
	DB       *pgxpool.Pool
	Verifier *serviceauth.Verifier
	Source   string
	Applier  Applier
}

// Register mounts the receiver at the source's fixed decision path. The
// receiver verifies its own caller, so it can sit on the root engine.
func (r *Receiver) Register(engine *gin.Engine) {
	if r == nil || engine == nil {
		return
	}
	path, ok := DecisionPaths()[r.Source]
	if !ok {
		panic("verificationintake: unknown decision source " + r.Source)
	}
	engine.POST(path, r.Handle)
}

// Handle is the gin handler.
func (r *Receiver) Handle(c *gin.Context) {
	if r.Verifier == nil {
		c.AbortWithStatusJSON(http.StatusServiceUnavailable, gin.H{"success": false})
		return
	}
	caller, err := r.Verifier.VerifyRequest(c.Request)
	if err != nil {
		c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"success": false})
		return
	}
	if caller != VerificationService {
		c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"success": false})
		return
	}
	raw, err := io.ReadAll(io.LimitReader(c.Request.Body, 64<<10))
	if err != nil {
		c.AbortWithStatusJSON(http.StatusBadRequest, gin.H{"success": false})
		return
	}
	var event DecisionEvent
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.DisallowUnknownFields()
	if err = decoder.Decode(&event); err != nil || event.Validate() != nil || event.SourceService != r.Source {
		c.AbortWithStatusJSON(http.StatusUnprocessableEntity, gin.H{"success": false})
		return
	}
	outcome, err := r.Receive(c.Request.Context(), event)
	if err != nil {
		c.AbortWithStatusJSON(http.StatusServiceUnavailable, gin.H{"success": false})
		return
	}
	c.JSON(http.StatusOK, gin.H{"success": true, "data": gin.H{"event_id": event.EventID, "outcome": outcome}})
}

// Receive applies one validated event exactly once. A duplicate event id
// returns its first outcome; a decision older than the one already applied
// for the subject is recorded STALE and changes nothing.
func (r *Receiver) Receive(ctx context.Context, event DecisionEvent) (string, error) {
	var outcome string
	err := pgx.BeginFunc(ctx, r.DB, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `INSERT INTO verification_decision_inbox(event_id,case_id,subject_type,subject_id,decision,source_version,outcome)
			VALUES($1,$2,$3,$4,$5,$6,'RECEIVING') ON CONFLICT DO NOTHING`, event.EventID, event.CaseID, event.SubjectType, event.SubjectID, event.Decision, event.SourceVersion)
		if err != nil {
			return err
		}
		if tag.RowsAffected() == 0 {
			return tx.QueryRow(ctx, `SELECT outcome FROM verification_decision_inbox WHERE event_id=$1`, event.EventID).Scan(&outcome)
		}
		// Serialize decisions per subject, even the first one.
		if _, err = tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 0))`, "verification-decision:"+event.SubjectType+":"+event.SubjectID); err != nil {
			return err
		}
		var currentCase string
		var currentVersion int64
		var currentAt time.Time
		err = tx.QueryRow(ctx, `SELECT case_id, source_version, decided_at FROM verification_subject_decisions WHERE subject_type=$1 AND subject_id=$2`, event.SubjectType, event.SubjectID).
			Scan(&currentCase, &currentVersion, &currentAt)
		switch {
		case errors.Is(err, pgx.ErrNoRows):
		case err != nil:
			return err
		case currentCase == event.CaseID && event.SourceVersion <= currentVersion,
			currentCase != event.CaseID && event.DecidedAt.Before(currentAt):
			outcome = OutcomeStale
		}
		if outcome == "" {
			switch err = r.Applier.ApplyVerificationDecision(ctx, tx, event); {
			case errors.Is(err, ErrSubjectNotFound):
				outcome = OutcomeSubjectNotFound
			case err != nil:
				return err
			default:
				outcome = OutcomeApplied
				if _, err = tx.Exec(ctx, `INSERT INTO verification_subject_decisions(subject_type,subject_id,case_id,source_version,decision,status,reason_code,decided_at)
					VALUES($1,$2,$3,$4,$5,$6,NULLIF($7,''),$8)
					ON CONFLICT (subject_type,subject_id) DO UPDATE SET case_id=EXCLUDED.case_id, source_version=EXCLUDED.source_version, decision=EXCLUDED.decision,
					 status=EXCLUDED.status, reason_code=EXCLUDED.reason_code, decided_at=EXCLUDED.decided_at, updated_at=now()`,
					event.SubjectType, event.SubjectID, event.CaseID, event.SourceVersion, event.Decision, event.Status, event.ReasonCode, event.DecidedAt); err != nil {
					return err
				}
			}
		}
		_, err = tx.Exec(ctx, `UPDATE verification_decision_inbox SET outcome=$2 WHERE event_id=$1`, event.EventID, outcome)
		return err
	})
	return outcome, err
}
