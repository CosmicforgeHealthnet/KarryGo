package admininvestigations

import (
	"context"
	"errors"

	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/jackc/pgx/v5"
)

// Membership subject kinds and the Fleet table that holds each one. The
// subject's own row version is the command's version fence, so HQ always
// decides on the standing it last read, whoever changed it since.
var membershipTables = map[string]string{
	"organization-staff":   "fleet_partner_organization_users",
	"provider-memberships": "fleet_partner_organization_provider_memberships",
}

// MembershipLifecycle moves an organization staff membership or a provider
// membership through Fleet's own state machine inside the command
// transaction (history, audit, session revocation for staff, outbox event).
// ErrTransitionRefused means the move is not allowed from the current status;
// ErrVersionConflict means the row moved since HQ read it.
type MembershipLifecycle interface {
	ChangeStaffStatusTx(ctx context.Context, tx pgx.Tx, organizationID, memberID, status, reasonCode, staffRef, decisionID string, expectedVersion int64) error
	ChangeProviderMembershipTx(ctx context.Context, tx pgx.Tx, organizationID, membershipID, status, reasonCode, staffRef, decisionID string, expectedVersion int64) error
}

// ErrVersionConflict is returned by a MembershipLifecycle for a stale version.
var ErrVersionConflict = errors.New("admininvestigations: membership version conflict")

const statusSuspended = "SUSPENDED"

func isMembershipAction(action string) bool {
	return action == "SUSPEND_MEMBERSHIP" || action == "REINSTATE_MEMBERSHIP"
}

func readMembership(ctx context.Context, tx pgx.Tx, kind, id string, lock bool) (org, status string, version int64, err error) {
	table, ok := membershipTables[kind]
	if !ok {
		return "", "", 0, admincommand.ErrNotFound
	}
	query := `SELECT organization_id,status,version FROM ` + table + ` WHERE id=$1`
	if lock {
		query += ` FOR UPDATE`
	}
	err = tx.QueryRow(ctx, query, id).Scan(&org, &status, &version)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", "", 0, admincommand.ErrNotFound
	}
	return org, status, version, err
}

// suspendable is the set of standings a suspension may start from, mirroring
// each Fleet state machine (staff: invited/active; providers: active or
// temporarily unavailable).
func suspendable(kind, status string) bool {
	if kind == "organization-staff" {
		return status == "ACTIVE" || status == "INVITED"
	}
	return status == "ACTIVE" || status == "TEMPORARILY_UNAVAILABLE"
}

func (e Executor) applyMembership(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var none admincommand.Transition
	if in.CaseRef != "" {
		return none, admincommand.ErrRejected
	}
	org, status, version, err := readMembership(ctx, tx, in.SubjectKind, in.SubjectID, true)
	if err != nil {
		return none, err
	}
	if org != in.Scope.Organization || org != in.Scope.Tenant {
		return none, admincommand.ErrNotFound
	}
	if version != in.ExpectedVersion {
		return none, admincommand.ErrConflict
	}
	if e.Memberships == nil {
		return none, admincommand.ErrRejected
	}
	target, reason, verb := statusSuspended, in.Params["reason"], "SUSPENDED_"+in.Params["reason"]
	if in.Action == "REINSTATE_MEMBERSHIP" {
		if status != statusSuspended {
			return none, admincommand.ErrRejected
		}
		target, reason, verb = statusActive, "PLATFORM_SUSPENSION_LIFTED", "REINSTATED"
	} else if !suspendable(in.SubjectKind, status) {
		return none, admincommand.ErrRejected
	}
	if in.SubjectKind == "organization-staff" {
		err = e.Memberships.ChangeStaffStatusTx(ctx, tx, org, in.SubjectID, target, reason, in.Staff, in.DecisionID, version)
	} else {
		err = e.Memberships.ChangeProviderMembershipTx(ctx, tx, org, in.SubjectID, target, reason, in.Staff, in.DecisionID, version)
	}
	switch {
	case errors.Is(err, ErrTransitionRefused):
		return none, admincommand.ErrRejected
	case errors.Is(err, ErrVersionConflict):
		return none, admincommand.ErrConflict
	case err != nil:
		return none, err
	}
	_, next, nextVersion, err := readMembership(ctx, tx, in.SubjectKind, in.SubjectID, false)
	if err != nil {
		return none, err
	}
	if nextVersion != version+1 || next != target {
		return none, admincommand.ErrConflict
	}
	prefix := "MEMBERSHIP_"
	if in.SubjectKind == "organization-staff" {
		prefix = "STAFF_"
	}
	return admincommand.Transition{PriorVersion: version, PriorState: status, ResultingState: next, Outcome: prefix + verb}, nil
}
