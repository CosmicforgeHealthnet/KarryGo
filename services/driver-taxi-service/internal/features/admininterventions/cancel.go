package admininterventions

import (
	"context"
	"errors"

	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/jackc/pgx/v5"
)

// StandingCancellationRequested is reported while an HQ cancellation waits
// for Taxi's own customer cancel path.
const StandingCancellationRequested = "CANCELLATION_REQUESTED"

// customerCancellable mirrors the booking repository's cancellableByCustomer
// guard: HQ may cancel exactly what the customer could still cancel.
var customerCancellable = map[string]bool{"pending_match": true, "awaiting_acceptance": true, "accepted": true, "en_route_pickup": true, "arrived_at_pickup": true}

// applyCancel records an HQ-approved cancellation of an independent ride. The
// ride itself is cancelled afterwards by the booking feature's own
// CancelByCustomer path (provider release, outbox, wallet refund of held
// escrow); see booking/usecases.AdminCanceller.
func (e *Executor) applyCancel(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var none admincommand.Transition
	if in.SubjectKind != KindIndependentRides {
		return none, admincommand.ErrRejected
	}
	if _, err := subject(ctx, tx, in.SubjectKind, in.SubjectID); err != nil {
		return none, err
	}
	var status string
	err := tx.QueryRow(ctx, `SELECT status FROM taxi_bookings WHERE id=$1::uuid FOR UPDATE`, in.SubjectID).Scan(&status)
	if errors.Is(err, pgx.ErrNoRows) {
		return none, admincommand.ErrNotFound
	}
	if err != nil {
		return none, err
	}
	version, restriction, _, err := readStanding(ctx, tx, in.SubjectKind, in.SubjectID, true)
	if err != nil {
		return none, err
	}
	if version != in.ExpectedVersion {
		return none, admincommand.ErrConflict
	}
	prior, err := standingState(ctx, tx, in.SubjectKind, in.SubjectID, restriction, in.Now)
	if err != nil {
		return none, err
	}
	if prior == StandingCancellationRequested || !customerCancellable[status] {
		return none, admincommand.ErrRejected
	}
	r := admincancel.Request{DecisionID: in.DecisionID, SubjectKind: KindIndependentRides, BookingID: in.SubjectID, ReasonCode: in.Params["reason"], StaffRef: in.Staff, RequestedAt: in.Now}
	if in.Approval != nil {
		r.ApprovalID, r.ApproverRef = in.Approval.ApprovalID, in.Approval.ApproverRef
	}
	if err := admincancel.RequestTx(ctx, tx, r); err != nil {
		if errors.Is(err, admincancel.ErrOpen) {
			return none, admincommand.ErrRejected
		}
		return none, err
	}
	if err := writeStanding(ctx, tx, in.SubjectKind, in.SubjectID, version, "", in.Now); err != nil {
		return none, err
	}
	return admincommand.Transition{PriorVersion: version, PriorState: prior, ResultingState: StandingCancellationRequested, Outcome: "BOOKING_CANCELLATION_REQUESTED"}, nil
}
