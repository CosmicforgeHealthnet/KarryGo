package repositories

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

const taxPeriodColumns = `COALESCE(id,''),organization_id,period_key,starts_at,ends_at,status,closed_at,closed_by,close_reason,version`

func scanTaxPeriod(row pgx.Row) (models.TaxPeriod, error) {
	var p models.TaxPeriod
	err := row.Scan(&p.ID, &p.OrganizationID, &p.PeriodKey, &p.StartsAt, &p.EndsAt, &p.Status, &p.ClosedAt, &p.ClosedBy, &p.CloseReason, &p.Version)
	return p, err
}

// ListTaxPeriods returns the organization's stored tax periods, newest
// first. A month without a row is OPEN and is not listed.
func (r *Repository) ListTaxPeriods(ctx context.Context, organizationID string) ([]models.TaxPeriod, error) {
	rows, err := r.pool.Query(ctx, `SELECT `+taxPeriodColumns+` FROM fleet_partner_tax_periods WHERE organization_id=$1 ORDER BY starts_at DESC`, organizationID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.TaxPeriod{}
	for rows.Next() {
		p, err := scanTaxPeriod(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, p)
	}
	return out, rows.Err()
}

// CloseTaxPeriod records the period as CLOSED, creating its row if needed.
// It locks the row; a period already closed returns models.ErrTaxPeriodAlreadyClosed.
func (r *Repository) CloseTaxPeriod(ctx context.Context, q database.Querier, organizationID, key string, starts, ends time.Time, actorID, reason, stepUpReference string) (models.TaxPeriod, error) {
	if _, err := r.q(q).Exec(ctx, `INSERT INTO fleet_partner_tax_periods(id,organization_id,period_key,starts_at,ends_at) VALUES($1,$2,$3,$4,$5)
		ON CONFLICT (organization_id,period_key) DO NOTHING`, ids.New("txp"), organizationID, key, starts, ends); err != nil {
		return models.TaxPeriod{}, err
	}
	var status string
	if err := r.q(q).QueryRow(ctx, `SELECT status FROM fleet_partner_tax_periods WHERE organization_id=$1 AND period_key=$2 FOR UPDATE`, organizationID, key).Scan(&status); err != nil {
		return models.TaxPeriod{}, err
	}
	if status == models.TaxPeriodClosed {
		return models.TaxPeriod{}, models.ErrTaxPeriodAlreadyClosed
	}
	return scanTaxPeriod(r.q(q).QueryRow(ctx, `UPDATE fleet_partner_tax_periods SET status='CLOSED',closed_at=now(),closed_by=$3,close_reason=$4,step_up_reference=$5,version=version+1,updated_at=now()
		WHERE organization_id=$1 AND period_key=$2 RETURNING `+taxPeriodColumns, organizationID, key, actorID, reason, stepUpReference))
}

// ClosedTaxPeriodAt returns the key of the CLOSED period containing at, or
// "" when that instant falls in an open period.
func (r *Repository) ClosedTaxPeriodAt(ctx context.Context, q database.Querier, organizationID string, at time.Time) (string, error) {
	var key string
	err := r.q(q).QueryRow(ctx, `SELECT period_key FROM fleet_partner_tax_periods WHERE organization_id=$1 AND status='CLOSED' AND starts_at <= $2 AND ends_at > $2`,
		organizationID, at).Scan(&key)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return key, err
}

// InvoiceIssuedAt returns when an invoice was issued (nil when never).
func (r *Repository) InvoiceIssuedAt(ctx context.Context, q database.Querier, organizationID, id string) (*time.Time, error) {
	var at *time.Time
	err := r.q(q).QueryRow(ctx, `SELECT issued_at FROM fleet_partner_invoices WHERE organization_id=$1 AND id=$2`, organizationID, id).Scan(&at)
	return at, notFoundOnNoRows(err)
}
