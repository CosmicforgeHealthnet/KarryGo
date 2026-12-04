package repositories

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
)

// ---------------------------------------------------------------------------
// Reservations (Section 58.7)
// ---------------------------------------------------------------------------

const reservationCols = `id,organization_id,asset_id,reserved_from,reserved_to,purpose,status,created_by,version,created_at,updated_at`

func scanReservation(row pgx.Row) (models.Reservation, error) {
	var v models.Reservation
	e := row.Scan(&v.ID, &v.OrganizationID, &v.AssetID, &v.ReservedFrom, &v.ReservedTo, &v.Purpose, &v.Status, &v.CreatedBy, &v.Version, &v.CreatedAt, &v.UpdatedAt)
	return v, e
}

// InsertReservation records a reservation.
func (r *Repository) InsertReservation(ctx context.Context, q database.Querier, v *models.Reservation) error {
	out, e := scanReservation(r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_asset_reservations(id,organization_id,asset_id,reserved_from,reserved_to,purpose,status,created_by)VALUES($1,$2,$3,$4,$5,$6,$7,$8)RETURNING `+reservationCols, v.ID, v.OrganizationID, v.AssetID, v.ReservedFrom, v.ReservedTo, v.Purpose, v.Status, v.CreatedBy))
	if e == nil {
		*v = out
	}
	return e
}

// ReservationWindowTaken reports whether a live reservation or a planned or
// active provider assignment of the asset overlaps [from, to). Callers hold
// the asset row lock, which serializes reservation writers.
func (r *Repository) ReservationWindowTaken(ctx context.Context, q database.Querier, org, assetID string, from, to time.Time) (bool, error) {
	return r.exists(ctx, q, `SELECT EXISTS(SELECT 1 FROM fleet_partner_asset_reservations WHERE organization_id=$1 AND asset_id=$2 AND status IN('SCHEDULED','ACTIVE') AND reserved_from<$4 AND reserved_to>$3)
OR EXISTS(SELECT 1 FROM fleet_partner_asset_assignments WHERE organization_id=$1 AND asset_id=$2 AND status IN('PLANNED','ACTIVE') AND start_at<$4 AND(end_at IS NULL OR end_at>$3))`, org, assetID, from, to)
}

// SetReservationStatus moves one reservation from one live status to another.
func (r *Repository) SetReservationStatus(ctx context.Context, q database.Querier, org, id, from, to string) (models.Reservation, error) {
	return scanReservation(r.q(q).QueryRow(ctx, `UPDATE fleet_partner_asset_reservations SET status=$4,version=version+1,updated_at=now() WHERE organization_id=$1 AND id=$2 AND status=$3 RETURNING `+reservationCols, org, id, from, to))
}

// ActiveReservation returns the reservation holding the asset now, if any.
func (r *Repository) ActiveReservation(ctx context.Context, q database.Querier, org, assetID string) (models.Reservation, error) {
	return scanReservation(r.q(q).QueryRow(ctx, `SELECT `+reservationCols+` FROM fleet_partner_asset_reservations WHERE organization_id=$1 AND asset_id=$2 AND status='ACTIVE' ORDER BY reserved_from LIMIT 1`, org, assetID))
}

// DueReservations returns the reservations whose window has started
// (SCHEDULED) or ended (SCHEDULED or ACTIVE) at now.
func (r *Repository) DueReservations(ctx context.Context, org string, now time.Time) ([]models.Reservation, error) {
	rows, e := r.db.Query(ctx, `SELECT `+reservationCols+` FROM fleet_partner_asset_reservations WHERE organization_id=$1 AND((status='SCHEDULED' AND reserved_from<=$2)OR(status IN('SCHEDULED','ACTIVE') AND reserved_to<=$2)) ORDER BY reserved_from,id LIMIT 200`, org, now)
	if e != nil {
		return nil, e
	}
	return collect(rows, scanReservation)
}

// InspectionDueTransitions returns the AVAILABLE assets whose preventive
// maintenance is overdue (to become INSPECTION_DUE) and the INSPECTION_DUE
// assets that are no longer overdue (to return to AVAILABLE).
func (r *Repository) InspectionDueTransitions(ctx context.Context, org string) (due, cleared []string, e error) {
	overdue := `EXISTS(SELECT 1 FROM fleet_partner_maintenance_schedules s WHERE s.organization_id=a.organization_id AND s.asset_id=a.id AND s.status='ACTIVE' AND((s.next_due_date IS NOT NULL AND s.next_due_date<=CURRENT_DATE)OR(s.next_due_odometer IS NOT NULL AND s.next_due_odometer<=a.odometer)OR(s.next_due_hours IS NOT NULL AND s.next_due_hours<=a.operating_hours)))`
	rows, e := r.db.Query(ctx, `SELECT a.id FROM fleet_partner_assets a WHERE a.organization_id=$1 AND a.lifecycle_status='ACTIVE' AND a.operational_status='AVAILABLE' AND `+overdue+` ORDER BY a.id LIMIT 200`, org)
	if e != nil {
		return nil, nil, e
	}
	if due, e = collect(rows, scanString); e != nil {
		return nil, nil, e
	}
	rows, e = r.db.Query(ctx, `SELECT a.id FROM fleet_partner_assets a WHERE a.organization_id=$1 AND a.lifecycle_status='ACTIVE' AND a.operational_status='INSPECTION_DUE' AND NOT `+overdue+` ORDER BY a.id LIMIT 200`, org)
	if e != nil {
		return nil, nil, e
	}
	cleared, e = collect(rows, scanString)
	return due, cleared, e
}
