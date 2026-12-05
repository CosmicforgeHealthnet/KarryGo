// Package admincancel carries an HQ-approved booking cancellation from an
// owner's administrative command transaction to that owner's own cancel path.
//
// A booking owner's cancel path (Taxi, Dispatch, Hauling) is not a single
// database transaction: it releases matching, cancels trips and asks
// payment-wallet to refund held escrow through the wallet's refund process.
// None of that may run inside the administrative command transaction, and
// none of it may be re-implemented by an administrative shortcut. So the
// command records a durable request here (same transaction as the owner's
// immutable decision ledger row), and a worker executes the request through
// the owner's existing cancel usecase after the decision commits.
//
// The package never sets a booking state and never moves money.
package admincancel

import (
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"errors"
	"log"
	"regexp"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed schema.sql
var Schema string

// SchemaSHA256 lets each owner's migration prove it embeds this exact schema.
func SchemaSHA256() string {
	sum := sha256.Sum256([]byte(Schema))
	return hex.EncodeToString(sum[:])
}

const (
	StateRequested = "REQUESTED"
	StateCancelled = "CANCELLED"
	StateRefused   = "REFUSED"
	StateFailed    = "FAILED"
)

// ErrOpen means a cancellation request for the booking is still pending.
var ErrOpen = errors.New("admincancel: a cancellation request for this booking is already pending")

// ErrInvalid means the request is malformed.
var ErrInvalid = errors.New("admincancel: invalid cancellation request")

var token = regexp.MustCompile(`^[A-Z][A-Z0-9_]{0,63}$`)
var kind = regexp.MustCompile(`^[a-z][a-z0-9-]{0,63}$`)

// Request is one HQ-approved intent to cancel one booking.
type Request struct {
	DecisionID  string
	SubjectKind string
	BookingID   string
	ReasonCode  string
	StaffRef    string
	ApprovalID  string
	ApproverRef string
	RequestedAt time.Time
}

// Claimed is a request leased to a worker for one attempt.
type Claimed struct {
	Request
	Attempts int
}

// Outcome is a terminal result reported by the owner's canceller.
type Outcome struct {
	// State is StateCancelled or StateRefused.
	State string
	// Code is a closed token, e.g. CANCELLED_BY_ADMIN, ALREADY_ENDED,
	// IN_TRANSIT.
	Code string
}

func Cancelled(code string) Outcome { return Outcome{State: StateCancelled, Code: code} }
func Refused(code string) Outcome   { return Outcome{State: StateRefused, Code: code} }

// Canceller executes one request through the owner's own cancel path. A
// returned error is retried with backoff; an Outcome is final.
type Canceller func(ctx context.Context, c Claimed) (Outcome, error)

type execer interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

// RequestTx records a request inside the caller's transaction.
func RequestTx(ctx context.Context, tx execer, r Request) error {
	if r.DecisionID == "" || !kind.MatchString(r.SubjectKind) || r.BookingID == "" || len(r.BookingID) > 128 ||
		!token.MatchString(r.ReasonCode) || r.StaffRef == "" || (r.ApprovalID == "") != (r.ApproverRef == "") ||
		(r.ApproverRef != "" && r.ApproverRef == r.StaffRef) || r.RequestedAt.IsZero() {
		return ErrInvalid
	}
	var approval, approver any
	if r.ApprovalID != "" {
		approval, approver = r.ApprovalID, r.ApproverRef
	}
	_, err := tx.Exec(ctx, `INSERT INTO admin_booking_cancellations(decision_id,subject_kind,booking_id,reason_code,staff_ref,approval_id,approver_ref,requested_at,next_attempt_at,updated_at)
 VALUES($1,$2,$3,$4,$5,$6,$7,$8,$8,$8)`, r.DecisionID, r.SubjectKind, r.BookingID, r.ReasonCode, r.StaffRef, approval, approver, r.RequestedAt)
	var pg *pgconn.PgError
	if errors.As(err, &pg) && pg.Code == "23505" {
		return ErrOpen
	}
	return err
}

// OpenTx reports whether a request for the booking is still pending.
func OpenTx(ctx context.Context, q execer, subjectKind, bookingID string) (bool, error) {
	var open bool
	err := q.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM admin_booking_cancellations WHERE subject_kind=$1 AND booking_id=$2 AND state='REQUESTED')`, subjectKind, bookingID).Scan(&open)
	return open, err
}

// Worker drains due requests through an owner's Canceller.
type Worker struct {
	DB          *pgxpool.Pool
	Cancel      Canceller
	Batch       int
	Lease       time.Duration
	MaxAttempts int
	Now         func() time.Time
	Name        string
}

func (w *Worker) now() time.Time {
	if w.Now != nil {
		return w.Now().UTC()
	}
	return time.Now().UTC()
}

func (w *Worker) defaults() (int, time.Duration, int) {
	batch, lease, max := w.Batch, w.Lease, w.MaxAttempts
	if batch <= 0 {
		batch = 10
	}
	if lease <= 0 {
		lease = 2 * time.Minute
	}
	if max <= 0 {
		max = 8
	}
	return batch, lease, max
}

func backoff(attempt int) time.Duration {
	d := 15 * time.Second
	for i := 1; i < attempt && d < 30*time.Minute; i++ {
		d *= 2
	}
	if d > 30*time.Minute {
		d = 30 * time.Minute
	}
	return d
}

// claim leases up to batch due requests.
func (w *Worker) claim(ctx context.Context) ([]Claimed, error) {
	batch, lease, _ := w.defaults()
	now := w.now()
	rows, err := w.DB.Query(ctx, `UPDATE admin_booking_cancellations c SET attempts=c.attempts+1, lease_until=$2, updated_at=$1
 WHERE c.decision_id IN (SELECT decision_id FROM admin_booking_cancellations WHERE state='REQUESTED' AND next_attempt_at<=$1 AND (lease_until IS NULL OR lease_until<$1) ORDER BY next_attempt_at, decision_id LIMIT $3 FOR UPDATE SKIP LOCKED)
 RETURNING c.decision_id::text,c.subject_kind,c.booking_id,c.reason_code,c.staff_ref,COALESCE(c.approval_id::text,''),COALESCE(c.approver_ref,''),c.requested_at,c.attempts`, now, now.Add(lease), batch)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Claimed
	for rows.Next() {
		var c Claimed
		if err := rows.Scan(&c.DecisionID, &c.SubjectKind, &c.BookingID, &c.ReasonCode, &c.StaffRef, &c.ApprovalID, &c.ApproverRef, &c.RequestedAt, &c.Attempts); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// finish records a terminal state; only a still-pending row changes.
func (w *Worker) finish(ctx context.Context, id, state, code string) error {
	_, err := w.DB.Exec(ctx, `UPDATE admin_booking_cancellations SET state=$2,outcome=$3,finished_at=$4,lease_until=NULL,updated_at=$4 WHERE decision_id=$1 AND state='REQUESTED'`, id, state, code, w.now())
	return err
}

// RunOnce processes one batch and returns how many requests were attempted.
func (w *Worker) RunOnce(ctx context.Context) (int, error) {
	if w.DB == nil || w.Cancel == nil {
		return 0, ErrInvalid
	}
	_, _, max := w.defaults()
	claimed, err := w.claim(ctx)
	if err != nil {
		return 0, err
	}
	for _, c := range claimed {
		outcome, cancelErr := w.Cancel(ctx, c)
		if cancelErr == nil && (outcome.State == StateCancelled || outcome.State == StateRefused) && token.MatchString(outcome.Code) {
			if err := w.finish(ctx, c.DecisionID, outcome.State, outcome.Code); err != nil {
				return len(claimed), err
			}
			continue
		}
		if cancelErr == nil {
			cancelErr = errors.New("canceller returned no terminal outcome")
		}
		log.Printf("admincancel %s: booking=%s decision=%s attempt=%d: %v", w.Name, c.BookingID, c.DecisionID, c.Attempts, cancelErr)
		if c.Attempts >= max {
			if err := w.finish(ctx, c.DecisionID, StateFailed, "RETRIES_EXHAUSTED"); err != nil {
				return len(claimed), err
			}
			continue
		}
		if _, err := w.DB.Exec(ctx, `UPDATE admin_booking_cancellations SET lease_until=NULL,next_attempt_at=$2,updated_at=$3 WHERE decision_id=$1 AND state='REQUESTED'`, c.DecisionID, w.now().Add(backoff(c.Attempts)), w.now()); err != nil {
			return len(claimed), err
		}
	}
	return len(claimed), nil
}

// Run drains requests until ctx is cancelled.
func (w *Worker) Run(ctx context.Context, interval time.Duration) {
	if interval <= 0 {
		interval = 5 * time.Second
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		if _, err := w.RunOnce(ctx); err != nil && ctx.Err() == nil {
			log.Printf("admincancel %s: %v", w.Name, err)
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}
