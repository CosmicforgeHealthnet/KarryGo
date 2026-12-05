package hqops

import (
	"context"
	"errors"
	"time"

	"cosmicforge/logistics/services/admin-backoffice-service/internal/security"
	"github.com/jackc/pgx/v5/pgxpool"
)

// PricingApprovalKind marks admin_hq_approvals rows that authorize one Pricing
// write (migration 009).
const PricingApprovalKind = "PRICING"

// ConsumePricingApproval records HQ's approval for one Pricing write as an
// APPROVED row (source HQ) bound to the Bridge's subject and intent digest and
// consumes it for consumer, in its own transaction, before Pricing is called.
//
// consumer is the Pricing idempotency identity. A retry of the very same
// write (same approval, intent and consumer) is a replay: Pricing returns its
// stored outcome, so the already-consumed approval is accepted again for that
// consumer only. Any other reuse is refused with ErrApproval.
func ConsumePricingApproval(ctx context.Context, db *pgxpool.Pool, hq *security.HQDecision, approvalID, subject, intentDigest, requester, purpose, consumer string, sc Scope, now time.Time) (string, error) {
	if db == nil {
		return "", ErrDisabled
	}
	if hq == nil || consumer == "" {
		return "", ErrApproval
	}
	tx, err := db.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer tx.Rollback(ctx)
	approver, _, err := consume(ctx, tx, hq, approvalID, PricingApprovalKind, subject, intentDigest, requester, purpose, consumer, sc, now)
	if errors.Is(err, ErrApproval) {
		// Replay of the same write: the approval is already bound to it.
		var replayApprover string
		e := tx.QueryRow(ctx, `SELECT approver_ref FROM admin_hq_approvals WHERE id::text=$1 AND kind=$2 AND subject_ref=$3 AND intent_digest=$4 AND requester_ref=$5 AND status='CONSUMED' AND consumed_by=$6 AND source='HQ' AND approver_ref=$7 AND market=$8 AND zone=$9 AND organization_ref=$10 AND tenant_ref=$11`, approvalID, PricingApprovalKind, subject, intentDigest, requester, consumer, hq.Approver, sc.Market, sc.Zone, sc.Organization, sc.Tenant).Scan(&replayApprover)
		if e != nil {
			// No row bound to this write, or the transaction is unusable.
			return "", ErrApproval
		}
		return replayApprover, tx.Commit(ctx)
	}
	if err != nil {
		return "", err
	}
	return approver, tx.Commit(ctx)
}
