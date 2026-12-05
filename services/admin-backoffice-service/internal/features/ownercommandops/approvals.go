package ownercommandops

import (
	"context"
	"errors"

	"cosmicforge/logistics/shared/go/admincommand"
	"cosmicforge/logistics/shared/go/adminpolicy"
	"cosmicforge/logistics/shared/go/adminread"
	"github.com/jackc/pgx/v5"
)

func (s *Service) approvalAudit(ctx context.Context, tx pgx.Tx, id, actor, event, reason string, q adminread.Query) error {
	_, err := tx.Exec(ctx, `INSERT INTO admin_command_approval_audit(approval_id,actor_ref,event,reason_code,policy_id,policy_version,policy_checksum) VALUES($1,$2,$3,$4,$5,$6,$7)`, id, actor, event, reason, q.PolicyID, q.PolicyVersion, q.PolicyChecksum)
	return err
}

const approvalColumns = `id::text,owner,action,subject_kind,subject_id,case_ref,expected_version,intent_digest,status,product,market,zone,organization_ref,tenant_ref,expires_at,decided_at,created_at,requester_ref,purpose_code`

func loadApproval(row pgx.Row) (admincommand.ApprovalView, string, string, error) {
	var v admincommand.ApprovalView
	var requester, purpose string
	err := row.Scan(&v.ApprovalID, &v.Owner, &v.Action, &v.SubjectKind, &v.SubjectID, &v.CaseRef, &v.ExpectedVersion, &v.IntentDigest, &v.Status, &v.Scope.Product, &v.Scope.Market, &v.Scope.Zone, &v.Scope.Organization, &v.Scope.Tenant, &v.ExpiresAt, &v.DecidedAt, &v.CreatedAt, &requester, &purpose)
	v.ExpiresAt, v.CreatedAt = v.ExpiresAt.UTC(), v.CreatedAt.UTC()
	if v.DecidedAt != nil {
		decided := v.DecidedAt.UTC()
		v.DecidedAt = &decided
	}
	return v, requester, purpose, err
}

// Approvals are decided in Centralized Admin (HQ), not here. The Bridge's
// former Propose and Decide flow is retired: its HTTP routes answer 410
// approval_moved_to_hq, and rows it recorded stay readable through Approval
// but are never consumed (begin only consumes source HQ rows).

// Approval returns an approval's current state to any staff member who holds
// the owner's read capability in exactly the same five-scope.
func (s *Service) Approval(ctx context.Context, actor adminpolicy.Actor, q adminread.Query, id string) (admincommand.ApprovalView, error) {
	if !s.ReadEnabled {
		return admincommand.ApprovalView{}, ErrDisabled
	}
	if !admincommand.CanonicalID(id) {
		return admincommand.ApprovalView{}, ErrNotFound
	}
	spec := s.Owner.Spec()
	if err := s.Authorize(ctx, actor, q, spec.ReadCapability); err != nil {
		return admincommand.ApprovalView{}, err
	}
	scope := Scope(q)
	view, _, _, err := loadApproval(s.DB.QueryRow(ctx, `SELECT `+approvalColumns+` FROM admin_command_approvals WHERE id=$1 AND owner=$2 AND product=$3 AND market=$4 AND zone=$5 AND organization_ref=$6 AND tenant_ref=$7`, id, spec.Owner, scope.Product, scope.Market, scope.Zone, scope.Organization, scope.Tenant))
	if errors.Is(err, pgx.ErrNoRows) {
		return admincommand.ApprovalView{}, ErrNotFound
	}
	if err == nil && view.Status == "PENDING" && !s.now().Before(view.ExpiresAt) {
		view.Status = "EXPIRED"
	}
	return view, err
}
