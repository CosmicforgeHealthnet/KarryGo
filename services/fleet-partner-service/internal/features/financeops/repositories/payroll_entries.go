package repositories

import (
	"context"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// Payroll entries (spec 57.6 payroll_entries) and stored provider
// statements (spec 57.6 provider_statements).

// RefreshPayrollEntries rebuilds a period's per-provider entries from the
// compensation items of calculationVersion inside the calculation
// transaction. A provider no longer paid in the new calculation loses the
// entry (the period is not yet approved, so nothing has been paid on it).
func (r *Repository) RefreshPayrollEntries(ctx context.Context, q database.Querier, organizationID, periodID, currency string, calculationVersion int64) (int, error) {
	if _, err := r.q(q).Exec(ctx, `DELETE FROM fleet_partner_payroll_entries e WHERE e.organization_id=$1 AND e.payroll_period_id=$2
		AND NOT EXISTS (SELECT 1 FROM fleet_partner_provider_compensation_items i WHERE i.organization_id=e.organization_id
		  AND i.payroll_period_id=e.payroll_period_id AND i.membership_id=e.membership_id AND i.calculation_version=$3)`,
		organizationID, periodID, calculationVersion); err != nil {
		return 0, err
	}
	tag, err := r.q(q).Exec(ctx, `INSERT INTO fleet_partner_payroll_entries(id,organization_id,payroll_period_id,membership_id,currency,calculation_version,gross_minor,deduction_minor,net_minor,breakdown)
		SELECT 'pye_'||md5(i.payroll_period_id||':'||i.membership_id), i.organization_id, i.payroll_period_id, i.membership_id, $4, $3,
		       COALESCE(sum(i.amount_minor) FILTER (WHERE i.amount_minor > 0),0),
		       COALESCE(-sum(i.amount_minor) FILTER (WHERE i.amount_minor < 0),0),
		       sum(i.amount_minor),
		       jsonb_agg(jsonb_build_object('itemId',i.id,'sourceType',i.source_type,'reasonCode',i.reason_code,'amountMinor',i.amount_minor) ORDER BY i.id)
		FROM fleet_partner_provider_compensation_items i
		WHERE i.organization_id=$1 AND i.payroll_period_id=$2 AND i.calculation_version=$3
		GROUP BY i.organization_id, i.payroll_period_id, i.membership_id
		ON CONFLICT (payroll_period_id, membership_id) DO UPDATE SET
		  calculation_version=EXCLUDED.calculation_version, currency=EXCLUDED.currency, gross_minor=EXCLUDED.gross_minor,
		  deduction_minor=EXCLUDED.deduction_minor, net_minor=EXCLUDED.net_minor, breakdown=EXCLUDED.breakdown,
		  status='CALCULATED', allocation_command_id=NULL, version=fleet_partner_payroll_entries.version+1, updated_at=now()`,
		organizationID, periodID, calculationVersion, currency)
	if err != nil {
		return 0, err
	}
	return int(tag.RowsAffected()), nil
}

// SetPayrollEntriesStatus moves every entry of a period from one status to
// the next.
func (r *Repository) SetPayrollEntriesStatus(ctx context.Context, q database.Querier, organizationID, periodID, from, to string) error {
	_, err := r.q(q).Exec(ctx, `UPDATE fleet_partner_payroll_entries SET status=$4,version=version+1,updated_at=now()
		WHERE organization_id=$1 AND payroll_period_id=$2 AND status=$3`, organizationID, periodID, from, to)
	return err
}

// LinkPayrollEntryAllocation records the allocation (posting operation)
// that paid a provider's payroll entry.
func (r *Repository) LinkPayrollEntryAllocation(ctx context.Context, organizationID, periodID, membershipID, operationID string) error {
	_, err := r.pool.Exec(ctx, `UPDATE fleet_partner_payroll_entries SET allocation_command_id=$4,version=version+1,updated_at=now()
		WHERE organization_id=$1 AND payroll_period_id=$2 AND membership_id=$3 AND allocation_command_id IS DISTINCT FROM $4`,
		organizationID, periodID, membershipID, operationID)
	return err
}

// PayrollEntries lists a period's entries.
func (r *Repository) PayrollEntries(ctx context.Context, organizationID, periodID string) ([]map[string]any, error) {
	rows, err := r.pool.Query(ctx, `SELECT row_to_json(e) FROM (SELECT id,membership_id AS "membershipId",currency,calculation_version AS "calculationVersion",
		gross_minor AS "grossMinor",deduction_minor AS "deductionMinor",net_minor AS "netMinor",breakdown,status,
		allocation_command_id AS "allocationCommandId",version FROM fleet_partner_payroll_entries
		WHERE organization_id=$1 AND payroll_period_id=$2 ORDER BY membership_id) e`, organizationID, periodID)
	if err != nil {
		return nil, err
	}
	return jsonList(rows)
}

// ProviderStatementActivity sums, per calendar month (UTC), a provider's
// completed allocations (company allocations and confirmed payroll
// postings), deductions (approved deductions, allocation and payroll
// reversals) and completed withdrawals.
func (r *Repository) ProviderStatementActivity(ctx context.Context, organizationID, membershipID string) ([]models.StatementActivity, error) {
	rows, err := r.pool.Query(ctx, `
		WITH moves AS (
		  SELECT date_trunc('month', COALESCE(completed_at, updated_at) AT TIME ZONE 'UTC') AS month, currency::text AS currency,
		         CASE WHEN allocation_type IN ('APPROVED_DEDUCTION','REVERSAL') THEN 0 ELSE amount_minor END AS alloc,
		         CASE WHEN allocation_type IN ('APPROVED_DEDUCTION','REVERSAL') THEN amount_minor ELSE 0 END AS ded,
		         0::bigint AS wd
		  FROM fleet_partner_provider_allocation_instructions
		  WHERE organization_id=$1 AND provider_membership_id=$2 AND status='COMPLETED'
		  UNION ALL
		  -- Payroll is paid to the sub-wallet through confirmed posting
		  -- operations, one per compensation item.
		  SELECT date_trunc('month', o.updated_at AT TIME ZONE 'UTC'), i.currency,
		         CASE WHEN o.operation_type='PROVIDER_ALLOCATION' THEN abs(i.amount_minor) ELSE 0 END,
		         CASE WHEN o.operation_type='PAYROLL_REVERSAL' THEN abs(i.amount_minor) ELSE 0 END, 0
		  FROM fleet_partner_financial_posting_operations o
		  JOIN fleet_partner_provider_compensation_items i ON i.organization_id=o.organization_id AND i.id=o.record_id
		  WHERE o.organization_id=$1 AND o.record_type='PAYROLL_ITEM' AND o.status='CONFIRMED'
		    AND o.operation_type IN ('PROVIDER_ALLOCATION','PAYROLL_REVERSAL') AND i.membership_id=$2
		  UNION ALL
		  SELECT date_trunc('month', COALESCE(completed_at, updated_at) AT TIME ZONE 'UTC'), currency::text, 0, 0, amount_minor
		  FROM fleet_partner_provider_withdrawal_requests
		  WHERE organization_id=$1 AND provider_membership_id=$2 AND status='COMPLETED'
		)
		SELECT to_char(month,'YYYY-MM'), currency, sum(alloc)::bigint, sum(ded)::bigint, sum(wd)::bigint, month
		FROM moves GROUP BY month, currency ORDER BY month, currency`, organizationID, membershipID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.StatementActivity{}
	for rows.Next() {
		var a models.StatementActivity
		if err := rows.Scan(&a.Period, &a.Currency, &a.Allocations, &a.Deductions, &a.Withdrawals, &a.MonthStart); err != nil {
			return nil, err
		}
		out = append(out, a)
	}
	return out, rows.Err()
}

// SaveProviderStatement stores one month's statement. A closed month's
// stored statement is never rewritten; an open month's is refreshed.
func (r *Repository) SaveProviderStatement(ctx context.Context, organizationID, membershipID string, s models.ProviderStatement) error {
	_, err := r.pool.Exec(ctx, `INSERT INTO fleet_partner_provider_statements(id,organization_id,membership_id,period,currency,opening_minor,allocations_minor,deductions_minor,withdrawals_minor,closing_minor,period_closed)
		VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
		ON CONFLICT (membership_id, period) DO UPDATE SET currency=EXCLUDED.currency, opening_minor=EXCLUDED.opening_minor,
		  allocations_minor=EXCLUDED.allocations_minor, deductions_minor=EXCLUDED.deductions_minor,
		  withdrawals_minor=EXCLUDED.withdrawals_minor, closing_minor=EXCLUDED.closing_minor,
		  period_closed=EXCLUDED.period_closed, generated_at=now()
		WHERE NOT fleet_partner_provider_statements.period_closed`,
		ids.New("pst"), organizationID, membershipID, s.Period, s.Currency, s.OpeningMinor, s.AllocationsMinor,
		s.DeductionsMinor, s.WithdrawalsMinor, s.ClosingMinor, s.PeriodClosed)
	return err
}

// StoredProviderStatements reads a provider's stored statements, newest first.
func (r *Repository) StoredProviderStatements(ctx context.Context, organizationID, membershipID string) ([]models.ProviderStatement, error) {
	rows, err := r.pool.Query(ctx, `SELECT period,currency,opening_minor,allocations_minor,deductions_minor,withdrawals_minor,closing_minor,period_closed,generated_at
		FROM fleet_partner_provider_statements WHERE organization_id=$1 AND membership_id=$2 ORDER BY period DESC`, organizationID, membershipID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.ProviderStatement{}
	for rows.Next() {
		var s models.ProviderStatement
		if err := rows.Scan(&s.Period, &s.Currency, &s.OpeningMinor, &s.AllocationsMinor, &s.DeductionsMinor, &s.WithdrawalsMinor, &s.ClosingMinor, &s.PeriodClosed, &s.GeneratedAt); err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	return out, rows.Err()
}


