package admincommands

import (
	"context"
	"errors"
	"strings"

	"cosmicforge/logistics/shared/go/admincancel"
	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/jackc/pgx/v5"
)

const (
	subjectMissions            = "missions"
	stateCancellationRequested = "CANCELLATION_REQUESTED"
	missionCancellationOutcome = "BOOKING_CANCELLATION_REQUESTED"
)

// customerCancellable mirrors the booking repository's CancelByCustomer
// guard: HQ may cancel exactly what the customer could still cancel.
var customerCancellable = map[string]bool{"pending_match": true, "awaiting_acceptance": true, "accepted": true, "en_route_pickup": true, "arrived_at_pickup": true}

// missionState is the haulage booking's live status, or
// CANCELLATION_REQUESTED while an HQ cancellation waits for Hauling's own
// cancel path. organization is the booking's planning organization, if any.
func missionState(ctx context.Context, tx pgx.Tx, id string, lock bool) (state, status, organization string, err error) {
	query := `SELECT status,COALESCE(NULLIF(corporate_organization_id,''),winner_organization_id::text,'') FROM haulage_bookings WHERE id::text=$1`
	if lock {
		query += ` FOR UPDATE`
	}
	err = tx.QueryRow(ctx, query, id).Scan(&status, &organization)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", "", "", admincommand.ErrNotFound
	}
	if err != nil {
		return "", "", "", err
	}
	open, err := admincancel.OpenTx(ctx, tx, subjectMissions, id)
	if err != nil {
		return "", "", "", err
	}
	if open {
		return stateCancellationRequested, status, organization, nil
	}
	return strings.ToUpper(status), status, organization, nil
}

// cancelBooking records an HQ-approved cancellation of a haulage booking. The
// booking is cancelled afterwards by the booking feature's own CancelBooking
// path (match cancel, lock release, provider notification and the wallet
// refund of held escrow); see booking/usecases.AdminCanceller.
func (e *Executor) cancelBooking(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var none admincommand.Transition
	if in.SubjectKind != subjectMissions {
		return none, admincommand.ErrRejected
	}
	prior, status, organization, err := missionState(ctx, tx, in.SubjectID, true)
	if err != nil {
		return none, err
	}
	if err := requireOptionalTenant(in, organization); err != nil {
		return none, err
	}
	if _, err := fence(ctx, tx, in); err != nil {
		return none, err
	}
	if prior == stateCancellationRequested || !customerCancellable[status] {
		return none, admincommand.ErrRejected
	}
	r := admincancel.Request{DecisionID: in.DecisionID, SubjectKind: subjectMissions, BookingID: in.SubjectID, ReasonCode: in.Params["reason"], StaffRef: in.Staff, RequestedAt: in.Now}
	if in.Approval != nil {
		r.ApprovalID, r.ApproverRef = in.Approval.ApprovalID, in.Approval.ApproverRef
	}
	if err := admincancel.RequestTx(ctx, tx, r); err != nil {
		if errors.Is(err, admincancel.ErrOpen) {
			return none, admincommand.ErrRejected
		}
		return none, err
	}
	if err := advanceHead(ctx, tx, in, stateCancellationRequested, organization); err != nil {
		return none, err
	}
	return admincommand.Transition{PriorVersion: in.ExpectedVersion, PriorState: prior, ResultingState: stateCancellationRequested, Outcome: missionCancellationOutcome}, nil
}
