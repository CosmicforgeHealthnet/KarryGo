package adminintervention

import (
	"context"
	"errors"
	"regexp"
	"strings"

	"cosmicforge/logistics/services/dispatch-delivery-service/internal/features/deliveryrecovery"
	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// Subject kinds handled here rather than by the delivery-recovery engines.
const (
	SubjectRiders   = "riders"
	SubjectBookings = "bookings"
)

// Rider account standing reported to HQ.
const (
	RiderActive                = "ACTIVE"
	RiderAccountSuspended      = "ACCOUNT_SUSPENDED"
	RiderInactive              = "INACTIVE"
	RiderVerificationSuspended = "VERIFICATION_SUSPENDED"
	BookingCancellationPending = "CANCELLATION_REQUESTED"
)

// liveTripStatuses are the trip states in which a rider is carrying or about
// to carry a package. Suspending then would strand a customer; HQ reassigns
// the mission first (REQUEST_REASSIGNMENT).
const liveTripStatuses = `('assigned','en_route_pickup','arrived_pickup','in_progress','proof_submitted')`

var nonToken = regexp.MustCompile(`[^A-Z0-9_]+`)

func stateToken(value string) string {
	v := nonToken.ReplaceAllString(strings.ToUpper(strings.TrimSpace(value)), "_")
	v = strings.Trim(v, "_")
	if v == "" || v[0] < 'A' || v[0] > 'Z' {
		return "UNKNOWN"
	}
	if len(v) > 64 {
		v = v[:64]
	}
	return v
}

func canonical(id string) bool {
	parsed, err := uuid.Parse(id)
	return err == nil && parsed != uuid.Nil && parsed.String() == id
}

// riderState is the rider's account standing as the availability gate and
// the matching authority see it.
func riderState(ctx context.Context, tx pgx.Tx, id string, lock bool) (string, bool, error) {
	if !canonical(id) {
		return "", false, admincommand.ErrNotFound
	}
	query := `SELECT p.is_active,p.verification_status,COALESCE(s.state,'') FROM providers p LEFT JOIN dispatch_rider_account_suspensions s ON s.provider_id=p.id WHERE p.id=$1::uuid`
	if lock {
		query += ` FOR UPDATE OF p`
	}
	var active bool
	var verification, suspension string
	err := tx.QueryRow(ctx, query, id).Scan(&active, &verification, &suspension)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", false, admincommand.ErrNotFound
	}
	if err != nil {
		return "", false, err
	}
	switch {
	case suspension == "SUSPENDED":
		return RiderAccountSuspended, active, nil
	case !active:
		return RiderInactive, active, nil
	case verification == "suspended":
		return RiderVerificationSuspended, active, nil
	}
	return RiderActive, active, nil
}

// suspendRider withdraws an active rider's account from operations: the
// account is deactivated (the availability gate refuses to go online and the
// matching authority treats the rider as suspended) and the rider is taken
// offline. A rider on a live trip is refused.
func suspendRider(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (deliveryrecovery.InterventionResult, error) {
	state, active, err := riderState(ctx, tx, in.SubjectID, true)
	if err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	if state != RiderActive && state != RiderVerificationSuspended || !active {
		return deliveryrecovery.InterventionResult{}, admincommand.ErrRejected
	}
	var live bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS(SELECT 1 FROM trips WHERE provider_id=$1::uuid AND status IN `+liveTripStatuses+`)`, in.SubjectID).Scan(&live); err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	if live {
		return deliveryrecovery.InterventionResult{}, admincommand.ErrRejected
	}
	if _, err := tx.Exec(ctx, `UPDATE providers SET is_active=false,updated_at=$2 WHERE id=$1::uuid`, in.SubjectID, in.Now); err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	if _, err := tx.Exec(ctx, `UPDATE provider_availability SET status='offline',session_start=NULL,last_changed_at=$2 WHERE provider_id=$1::uuid AND status<>'offline'`, in.SubjectID, in.Now); err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	if _, err := tx.Exec(ctx, `INSERT INTO dispatch_rider_account_suspensions(provider_id,state,reason_code,suspended_decision_id,suspended_by,suspended_at,updated_at)
 VALUES($1::uuid,'SUSPENDED',$2,$3,$4,$5,$5)
 ON CONFLICT (provider_id) DO UPDATE SET state='SUSPENDED',reason_code=EXCLUDED.reason_code,suspended_decision_id=EXCLUDED.suspended_decision_id,suspended_by=EXCLUDED.suspended_by,suspended_at=EXCLUDED.suspended_at,reinstated_decision_id=NULL,reinstated_by=NULL,reinstated_at=NULL,updated_at=EXCLUDED.updated_at
 WHERE dispatch_rider_account_suspensions.state='REINSTATED'`, in.SubjectID, in.Params["reason"], in.DecisionID, in.Staff, in.Now); err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	return deliveryrecovery.InterventionResult{PriorState: state, ResultingState: RiderAccountSuspended, Outcome: "RIDER_SUSPENDED_" + in.Params["reason"],
		Effect: map[string]any{"provider_id": in.SubjectID, "reason": in.Params["reason"]}}, nil
}

// reinstateRider reverses only an HQ account suspension. The rider stays
// offline and must pass every going-online gate again; a verification
// suspension decided in the HQ verification inbox is untouched.
func reinstateRider(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (deliveryrecovery.InterventionResult, error) {
	state, _, err := riderState(ctx, tx, in.SubjectID, true)
	if err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	if state != RiderAccountSuspended {
		return deliveryrecovery.InterventionResult{}, admincommand.ErrRejected
	}
	tag, err := tx.Exec(ctx, `UPDATE dispatch_rider_account_suspensions SET state='REINSTATED',reinstated_decision_id=$2,reinstated_by=$3,reinstated_at=$4,updated_at=$4 WHERE provider_id=$1::uuid AND state='SUSPENDED'`, in.SubjectID, in.DecisionID, in.Staff, in.Now)
	if err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	if tag.RowsAffected() != 1 {
		return deliveryrecovery.InterventionResult{}, admincommand.ErrConflict
	}
	if _, err := tx.Exec(ctx, `UPDATE providers SET is_active=true,updated_at=$2 WHERE id=$1::uuid`, in.SubjectID, in.Now); err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	next, _, err := riderState(ctx, tx, in.SubjectID, false)
	if err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	return deliveryrecovery.InterventionResult{PriorState: state, ResultingState: next, Outcome: "RIDER_REINSTATED", Effect: map[string]any{"provider_id": in.SubjectID}}, nil
}

// bookingState is the booking's live state, or CANCELLATION_REQUESTED while
// an HQ cancellation is waiting for Dispatch's own cancel path.
func bookingState(ctx context.Context, tx pgx.Tx, id string, lock bool) (string, string, string, error) {
	if !canonical(id) {
		return "", "", "", admincommand.ErrNotFound
	}
	query := `SELECT b.status,COALESCE((SELECT t.status FROM trips t WHERE t.booking_id=b.id ORDER BY t.created_at DESC LIMIT 1),'') FROM dispatch_bookings b WHERE b.id=$1::uuid`
	if lock {
		query += ` FOR UPDATE OF b`
	}
	var status, trip string
	err := tx.QueryRow(ctx, query, id).Scan(&status, &trip)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", "", "", admincommand.ErrNotFound
	}
	if err != nil {
		return "", "", "", err
	}
	open, err := admincancel.OpenTx(ctx, tx, SubjectBookings, id)
	if err != nil {
		return "", "", "", err
	}
	if open {
		return BookingCancellationPending, status, trip, nil
	}
	if trip != "" {
		return stateToken("TRIP_" + trip), status, trip, nil
	}
	return stateToken(status), status, trip, nil
}

// requestCancellation records an HQ-approved cancellation. It is executed by
// the booking feature's own cancel path (trip cancel, broadcast cancel and
// the wallet refund of held escrow) once this decision commits. Only a
// booking the customer could still cancel is accepted.
func requestCancellation(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (deliveryrecovery.InterventionResult, error) {
	state, status, trip, err := bookingState(ctx, tx, in.SubjectID, true)
	if err != nil {
		return deliveryrecovery.InterventionResult{}, err
	}
	if state == BookingCancellationPending || (status != "searching" && status != "accepted") {
		return deliveryrecovery.InterventionResult{}, admincommand.ErrRejected
	}
	switch trip {
	case "", "assigned", "en_route_pickup", "arrived_pickup":
	default:
		return deliveryrecovery.InterventionResult{}, admincommand.ErrRejected
	}
	r := admincancel.Request{DecisionID: in.DecisionID, SubjectKind: SubjectBookings, BookingID: in.SubjectID, ReasonCode: in.Params["reason"], StaffRef: in.Staff, RequestedAt: in.Now}
	if in.Approval != nil {
		r.ApprovalID, r.ApproverRef = in.Approval.ApprovalID, in.Approval.ApproverRef
	}
	if err := admincancel.RequestTx(ctx, tx, r); err != nil {
		if errors.Is(err, admincancel.ErrOpen) {
			return deliveryrecovery.InterventionResult{}, admincommand.ErrRejected
		}
		return deliveryrecovery.InterventionResult{}, err
	}
	return deliveryrecovery.InterventionResult{PriorState: state, ResultingState: BookingCancellationPending, Outcome: "BOOKING_CANCELLATION_REQUESTED",
		EffectRef: in.DecisionID, Effect: map[string]any{"booking_id": in.SubjectID, "reason": in.Params["reason"]}}, nil
}
