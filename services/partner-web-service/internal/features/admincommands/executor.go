// Package admincommands executes Centralized Admin (HQ) platform actions on
// partner API accounts and keys (KG4), inside the owner command transaction
// that also records the immutable decision ledger row.
package admincommands

import (
	"context"
	"errors"
	"strings"

	"cosmicforge/logistics/services/partner-web-service/internal/features/adminresources"
	"cosmicforge/logistics/shared/go/admincommand"
	"github.com/jackc/pgx/v5"
)

// Executor implements partner.admin-command.v1.
type Executor struct{}

// Spec is the closed partner command dictionary.
func Spec() admincommand.Spec { return admincommand.PartnerSpec() }

// Current reads the subject's version and upper-case status.
func (Executor) Current(ctx context.Context, tx pgx.Tx, kind, id string) (int64, string, error) {
	item, err := adminresources.Source().Read(ctx, tx, kind, id, false)
	if errors.Is(err, pgx.ErrNoRows) {
		return 0, "", admincommand.ErrNotFound
	}
	if err != nil {
		return 0, "", err
	}
	if item.SourceVersion == nil || item.Status == nil {
		return 0, "", admincommand.ErrNotFound
	}
	return *item.SourceVersion, *item.Status, nil
}

// Apply runs one action through the partner's own lifecycle:
//
//   - SUSPEND_PARTNER: active or pending -> suspended. The prior status is
//     kept for reinstatement; every dashboard session is revoked, and API key
//     authentication refuses a suspended partner's keys.
//   - REINSTATE_PARTNER: a platform-suspended partner returns to the status it
//     had. A partner suspended outside the platform action, or disabled, is
//     refused.
//   - REVOKE_PARTNER_KEY: an active key is revoked for good. No new secret is
//     created here; the partner issues a new key from its own dashboard.
//
// The status-change trigger advances version by exactly one.
func (Executor) Apply(ctx context.Context, tx pgx.Tx, in admincommand.Execution) (admincommand.Transition, error) {
	var out admincommand.Transition
	var status string
	var version int64
	switch in.SubjectKind {
	case "accounts":
		var preSuspension *string
		err := tx.QueryRow(ctx, `SELECT status, version, pre_suspension_status FROM partner_accounts WHERE id::text = $1 FOR UPDATE`, in.SubjectID).Scan(&status, &version, &preSuspension)
		if errors.Is(err, pgx.ErrNoRows) {
			return out, admincommand.ErrNotFound
		}
		if err != nil {
			return out, err
		}
		if version != in.ExpectedVersion {
			return out, admincommand.ErrConflict
		}
		switch in.Action {
		case "SUSPEND_PARTNER":
			if status != "active" && status != "pending" {
				return out, admincommand.ErrRejected
			}
			if _, err = tx.Exec(ctx, `UPDATE partner_accounts SET status = 'suspended', pre_suspension_status = $2, platform_suspension_reason = $3 WHERE id::text = $1`, in.SubjectID, status, in.Params["reason"]); err != nil {
				return out, err
			}
			if _, err = tx.Exec(ctx, `UPDATE partner_sessions SET revoked_at = now() WHERE partner_id::text = $1 AND revoked_at IS NULL`, in.SubjectID); err != nil {
				return out, err
			}
		case "REINSTATE_PARTNER":
			if status != "suspended" || preSuspension == nil {
				return out, admincommand.ErrRejected
			}
			if _, err = tx.Exec(ctx, `UPDATE partner_accounts SET status = pre_suspension_status, pre_suspension_status = NULL, platform_suspension_reason = NULL WHERE id::text = $1`, in.SubjectID); err != nil {
				return out, err
			}
		default:
			return out, admincommand.ErrRejected
		}
	case "api-keys":
		if in.Action != "REVOKE_PARTNER_KEY" {
			return out, admincommand.ErrRejected
		}
		err := tx.QueryRow(ctx, `SELECT status, version FROM partner_api_keys WHERE id::text = $1 FOR UPDATE`, in.SubjectID).Scan(&status, &version)
		if errors.Is(err, pgx.ErrNoRows) {
			return out, admincommand.ErrNotFound
		}
		if err != nil {
			return out, err
		}
		if version != in.ExpectedVersion {
			return out, admincommand.ErrConflict
		}
		if status != "active" {
			return out, admincommand.ErrRejected
		}
		if _, err = tx.Exec(ctx, `UPDATE partner_api_keys SET status = 'revoked', revoked_at = now(), revoked_by_platform = true WHERE id::text = $1`, in.SubjectID); err != nil {
			return out, err
		}
	default:
		return out, admincommand.ErrRejected
	}
	actualVersion, actualState, err := Executor{}.Current(ctx, tx, in.SubjectKind, in.SubjectID)
	if err != nil {
		return out, err
	}
	if actualVersion != version+1 {
		return out, admincommand.ErrConflict
	}
	return admincommand.Transition{PriorVersion: version, PriorState: strings.ToUpper(status), ResultingState: actualState, Outcome: "APPLIED_BY_OWNER"}, nil
}
