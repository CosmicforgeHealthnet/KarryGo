package verificationintake

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Enqueue records an intake request in the caller's transaction. It is
// idempotent per source + subject + submission: a second enqueue of the same
// submission is a no-op and reports false.
func Enqueue(ctx context.Context, tx pgx.Tx, req IntakeRequest) (bool, error) {
	req.ContractVersion, req.Product = IntakeContract, Product
	if req.Documents == nil {
		req.Documents = []Document{}
	}
	req.IdempotencyKey = IdempotencyKey(req.SourceService, req.SubjectType, req.SubjectID, req.SubmissionRef)
	if err := req.Validate(); err != nil {
		return false, err
	}
	payload, err := json.Marshal(req)
	if err != nil {
		return false, err
	}
	tag, err := tx.Exec(ctx, `INSERT INTO verification_intake_outbox(idempotency_key,subject_type,subject_id,submission_ref,payload)
		VALUES($1,$2,$3,$4,$5) ON CONFLICT DO NOTHING`, req.IdempotencyKey, req.SubjectType, req.SubjectID, req.SubmissionRef, payload)
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() == 1, nil
}

// Candidate is one completed submission a source service has detected.
type Candidate struct {
	SubjectType    string
	SubjectID      string
	OrganizationID string
	SubmissionRef  string
	Documents      []Document
	Applicant      []ApplicantField
	OwnerID        string
}

// Sweeper detects completed submissions from committed source state and
// enqueues them. Reading committed state (rather than hooking every write
// path) means a crash between a submission and its enqueue only delays the
// case; the next sweep finds it. The source's own state machine is untouched.
type Sweeper struct {
	DB     *pgxpool.Pool
	Source string
	// Query returns subject_type, subject_id, organization_id (nullable),
	// submission_ref, documents (JSONB array of Document), applicant (JSONB
	// array of ApplicantField, nullable) and owner_id (the provider a vehicle
	// belongs to, nullable) for every completed submission. It is wrapped so already-enqueued submissions are
	// skipped, then limited.
	Query string
	// OnEnqueue optionally moves the subject into its own "under review"
	// state in the same transaction (for example pending_review).
	OnEnqueue func(context.Context, pgx.Tx, Candidate) error
	Now       func() time.Time
}

// SweepOnce enqueues up to limit new submissions and returns how many.
func (s *Sweeper) SweepOnce(ctx context.Context, limit int) (int, error) {
	if s == nil || s.DB == nil || s.Query == "" {
		return 0, nil
	}
	if limit <= 0 {
		limit = 50
	}
	rows, err := s.DB.Query(ctx, `SELECT c.subject_type, c.subject_id, COALESCE(c.organization_id,''), c.submission_ref, COALESCE(c.documents,'[]'::jsonb), COALESCE(c.applicant,'[]'::jsonb), COALESCE(c.owner_id,'')
		FROM (`+s.Query+`) c
		WHERE NOT EXISTS (SELECT 1 FROM verification_intake_outbox o WHERE o.subject_type=c.subject_type AND o.subject_id=c.subject_id AND o.submission_ref=c.submission_ref)
		LIMIT $1`, limit)
	if err != nil {
		return 0, err
	}
	var candidates []Candidate
	for rows.Next() {
		var c Candidate
		var docs, applicant []byte
		if err = rows.Scan(&c.SubjectType, &c.SubjectID, &c.OrganizationID, &c.SubmissionRef, &docs, &applicant, &c.OwnerID); err != nil {
			rows.Close()
			return 0, err
		}
		if err = json.Unmarshal(docs, &c.Documents); err != nil {
			rows.Close()
			return 0, err
		}
		if err = json.Unmarshal(applicant, &c.Applicant); err != nil {
			rows.Close()
			return 0, err
		}
		candidates = append(candidates, c)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return 0, err
	}
	now := time.Now
	if s.Now != nil {
		now = s.Now
	}
	count := 0
	for _, c := range candidates {
		err = pgx.BeginFunc(ctx, s.DB, func(tx pgx.Tx) error {
			inserted, err := Enqueue(ctx, tx, IntakeRequest{SourceService: s.Source, SubjectType: c.SubjectType, SubjectID: c.SubjectID,
				OrganizationID: c.OrganizationID, SubmissionRef: c.SubmissionRef, Documents: c.Documents, SubmittedAt: now().UTC(), Applicant: CleanApplicant(c.Applicant), OwnerID: c.OwnerID})
			if err != nil || !inserted {
				return err
			}
			count++
			if s.OnEnqueue != nil {
				return s.OnEnqueue(ctx, tx, c)
			}
			return nil
		})
		if errors.Is(err, ErrInvalid) {
			log.Printf("verification intake sweep skipped invalid candidate subject_type=%s subject=%s", c.SubjectType, c.SubjectID)
			continue
		}
		if err != nil {
			return count, err
		}
	}
	return count, nil
}

// MaxAttempts bounds retries before a row is dead-lettered for an operator.
const MaxAttempts = 10

// Worker delivers queued intake requests with leasing and capped backoff.
type Worker struct {
	DB      *pgxpool.Pool
	Client  *Client
	Owner   string
	Notices NoticeSender
}

// Process delivers one batch.
func (w *Worker) Process(ctx context.Context, limit int) error {
	if w == nil || w.DB == nil || !w.Client.Configured() {
		return nil
	}
	if limit <= 0 {
		limit = 25
	}
	rows, err := w.DB.Query(ctx, `WITH due AS (
		SELECT id FROM verification_intake_outbox
		WHERE delivery_status IN ('PENDING','FAILED') AND next_attempt_at<=now()
		  AND (lease_expires_at IS NULL OR lease_expires_at<now())
		ORDER BY created_at LIMIT $1 FOR UPDATE SKIP LOCKED)
		UPDATE verification_intake_outbox o SET lease_owner=$2, lease_expires_at=now()+interval '60 seconds', attempts=attempts+1, updated_at=now()
		FROM due WHERE o.id=due.id RETURNING o.id::text, o.payload, o.attempts`, limit, w.Owner)
	if err != nil {
		return err
	}
	type record struct {
		id       string
		payload  []byte
		attempts int
	}
	var records []record
	for rows.Next() {
		var r record
		if err = rows.Scan(&r.id, &r.payload, &r.attempts); err != nil {
			rows.Close()
			return err
		}
		records = append(records, r)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, r := range records {
		var req IntakeRequest
		if err = json.Unmarshal(r.payload, &req); err != nil {
			w.fail(ctx, r.id, r.attempts, true, "UNREADABLE_PAYLOAD")
			continue
		}
		result, err := w.Client.Submit(ctx, req)
		if err == nil {
			_, _ = w.DB.Exec(ctx, `UPDATE verification_intake_outbox SET delivery_status='DELIVERED', delivered_at=now(), case_id=$2, lease_owner=NULL, lease_expires_at=NULL, last_error=NULL, updated_at=now() WHERE id=$1`, r.id, result.CaseID)
			continue
		}
		w.fail(ctx, r.id, r.attempts, errors.Is(err, ErrPermanent), "INTAKE_FAILED")
	}
	return nil
}

func (w *Worker) fail(ctx context.Context, id string, attempts int, permanent bool, code string) {
	status := "FAILED"
	if permanent || attempts >= MaxAttempts {
		status = "DEAD_LETTER"
	}
	backoff := time.Duration(1<<min(attempts, 8)) * 30 * time.Second
	_, _ = w.DB.Exec(ctx, `UPDATE verification_intake_outbox SET delivery_status=$2, next_attempt_at=now()+$3::interval, lease_owner=NULL, lease_expires_at=NULL, last_error=$4, updated_at=now() WHERE id=$1`,
		id, status, fmt.Sprintf("%d seconds", int64(backoff.Seconds())), code)
}

// Replay makes a dead-lettered intake eligible again.
func Replay(ctx context.Context, db *pgxpool.Pool, id string) error {
	tag, err := db.Exec(ctx, `UPDATE verification_intake_outbox SET delivery_status='PENDING', attempts=0, next_attempt_at=now(), last_error=NULL, updated_at=now() WHERE id::text=$1 AND delivery_status='DEAD_LETTER'`, id)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return errors.New("verificationintake: dead letter not found")
	}
	return nil
}

// Run sweeps and delivers on a ticker until ctx ends.
func Run(ctx context.Context, sweeper *Sweeper, worker *Worker, every time.Duration) error {
	if every <= 0 {
		every = 15 * time.Second
	}
	if worker.Notices != nil && worker.Client != nil {
		done := make(chan struct{})
		defer func() { <-done }()
		go func() {
			defer close(done)
			ticker := time.NewTicker(every)
			defer ticker.Stop()
			for {
				if err := DeliverNotices(ctx, worker.DB, worker.Client.Caller, worker.Notices); err != nil && ctx.Err() == nil {
					log.Print("verification notice delivery pending")
				}
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
				}
			}
		}()
	}
	ticker := time.NewTicker(every)
	defer ticker.Stop()
	for {
		if _, err := sweeper.SweepOnce(ctx, 50); err != nil && ctx.Err() == nil {
			log.Printf("verification intake sweep error=%v", err)
		}
		if err := worker.Process(ctx, 25); err != nil && ctx.Err() == nil {
			log.Printf("verification intake delivery error=%v", err)
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-ticker.C:
		}
	}
}
