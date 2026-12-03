package repositories

import (
	"context"
	"fmt"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
)

// Closure obligation codes evaluated against Fleet's own records (Section
// 58.1). Each query counts live obligations for one organization; zero means
// the obligation is clear as far as Fleet's authoritative data shows.
const (
	ObligationActiveMarketplaceRequests = "active_marketplace_requests"
	ObligationActiveAssignments         = "active_provider_assignments"
	ObligationActiveTrips               = "active_trips"
	ObligationUnsettledWallet           = "unsettled_wallet_operations"
	ObligationPendingWithdrawals        = "pending_withdrawals"
	ObligationOpenPayroll               = "open_payroll_periods"
	ObligationLegalHold                 = "legal_hold"
	ObligationPendingExports            = "pending_exports"
	ObligationOpenClaims                = "open_claims"
	ObligationOpenIncidents             = "open_incidents"
)

// closureObligationQueries are the per-obligation counts. Every query is
// scoped by organization_id ($1) and names only non-terminal states.
var closureObligationQueries = map[string]string{
	ObligationActiveMarketplaceRequests: `SELECT count(*) FROM fleet_partner_organization_request_offers
		WHERE organization_id=$1 AND status IN ('OFFERED','RESERVED')`,
	ObligationActiveAssignments: `SELECT (SELECT count(*) FROM fleet_partner_provider_assignments
			WHERE organization_id=$1 AND status IN ('CREATED','PENDING_PROVIDER_RESPONSE','ACCEPTED','READY_FOR_EXECUTION',
				'IN_PROGRESS','EXECUTION_START_PENDING','RECONCILIATION_REQUIRED'))
		+ (SELECT count(*) FROM fleet_partner_private_assignments
			WHERE organization_id=$1 AND status IN ('CREATED','PENDING_PROVIDER_RESPONSE','ACCEPTED','READY_FOR_EXECUTION',
				'IN_PROGRESS','REASSIGNMENT_REQUIRED'))`,
	ObligationActiveTrips: `SELECT count(*) FROM fleet_partner_trip_projections
		WHERE organization_id=$1 AND upper(trip_status) NOT IN ('COMPLETED','CANCELLED','FAILED','DELIVERED','EXPIRED')`,
	ObligationUnsettledWallet: `SELECT (SELECT count(*) FROM fleet_partner_provider_allocation_instructions
			WHERE organization_id=$1 AND status IN ('PENDING_APPROVAL','APPROVED','SUBMISSION_PENDING','PROCESSING',
				'UNKNOWN','FAILED_RETRYABLE','RECONCILING'))
		+ (SELECT count(*) FROM fleet_partner_financial_posting_operations
			WHERE organization_id=$1 AND status IN ('PENDING','RUNNING','OUTCOME_UNKNOWN','RETRY_SCHEDULED'))`,
	ObligationPendingWithdrawals: `SELECT count(*) FROM fleet_partner_provider_withdrawal_requests
		WHERE organization_id=$1 AND status IN ('REQUESTED','PENDING_APPROVAL','APPROVED','SUBMISSION_PENDING',
			'PROCESSING','UNKNOWN','FAILED_RETRYABLE','RECONCILING')`,
	ObligationOpenPayroll: `SELECT count(*) FROM fleet_partner_payroll_periods
		WHERE organization_id=$1 AND status IN ('DRAFT','CALCULATING','CALCULATED','PENDING_APPROVAL','APPROVED',
			'POSTING','PARTIALLY_POSTED','FAILED')`,
	ObligationLegalHold: `SELECT count(*) FROM fleet_partner_legal_holds
		WHERE organization_id=$1 AND status='ACTIVE'`,
	ObligationPendingExports: `SELECT count(*) FROM fleet_partner_export_jobs
		WHERE organization_id=$1 AND status IN ('PENDING','RUNNING')`,
	ObligationOpenClaims: `SELECT count(*) FROM fleet_partner_claims
		WHERE organization_id=$1 AND status IN ('DRAFT','SUBMITTED','UNDER_REVIEW','MORE_INFORMATION_REQUIRED',
			'APPROVED','PARTIALLY_APPROVED')`,
	ObligationOpenIncidents: `SELECT count(*) FROM fleet_partner_incidents
		WHERE organization_id=$1 AND status IN ('OPEN','INVESTIGATING','CONTAINED','CORRECTIVE_ACTION_REQUIRED')`,
}

// ClosureObligationCodes lists the obligations in evaluation order.
func ClosureObligationCodes() []string {
	return []string{
		ObligationActiveMarketplaceRequests, ObligationActiveAssignments, ObligationActiveTrips,
		ObligationUnsettledWallet, ObligationPendingWithdrawals, ObligationOpenPayroll,
		ObligationLegalHold, ObligationPendingExports, ObligationOpenClaims, ObligationOpenIncidents,
	}
}

// ClosureObligationRepository counts live closure obligations in Fleet data.
type ClosureObligationRepository struct {
	db database.Querier
}

// NewClosureObligationRepository builds the repository.
func NewClosureObligationRepository(db database.Querier) *ClosureObligationRepository {
	return &ClosureObligationRepository{db: db}
}

// CountObligation returns the number of live obligations of one kind.
func (r *ClosureObligationRepository) CountObligation(ctx context.Context, code string, organizationID string) (int, error) {
	query, ok := closureObligationQueries[code]
	if !ok {
		return 0, fmt.Errorf("organizations: unknown closure obligation %q", code)
	}
	var count int
	if err := r.db.QueryRow(ctx, query, organizationID).Scan(&count); err != nil {
		return 0, fmt.Errorf("organizations: count closure obligation %s: %w", code, err)
	}
	return count, nil
}
