package repositories

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/routes/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// Route assignments (spec 57.5).

const routeAssignmentColumns = `id,organization_id,route_plan_id,membership_id,COALESCE(asset_id,''),status,assigned_at,response_deadline,accepted_at,declined_at,version`

func scanRouteAssignment(row pgx.Row) (models.RouteAssignment, error) {
	var v models.RouteAssignment
	err := row.Scan(&v.ID, &v.OrganizationID, &v.RoutePlanID, &v.MembershipID, &v.AssetID, &v.Status,
		&v.AssignedAt, &v.ResponseDeadline, &v.AcceptedAt, &v.DeclinedAt, &v.Version)
	return v, noRows(err)
}

// ResolveAsset finds the organization asset a route's vehicle reference
// names (asset id, platform vehicle id or registration), or "".
func (r *Repository) ResolveAsset(ctx context.Context, q database.Querier, org, reference string) (string, error) {
	var id string
	err := r.q(q).QueryRow(ctx, `SELECT id FROM fleet_partner_assets WHERE organization_id=$1
		AND (id=$2 OR platform_vehicle_id=$2 OR registration_reference=$2) ORDER BY (id=$2) DESC LIMIT 1`, org, reference).Scan(&id)
	if err == pgx.ErrNoRows {
		return "", nil
	}
	return id, err
}

// InsertRouteAssignment records the publication's assignment.
func (r *Repository) InsertRouteAssignment(ctx context.Context, q database.Querier, v models.RouteAssignment) (models.RouteAssignment, error) {
	if v.ID == "" {
		v.ID = ids.New("rta")
	}
	return scanRouteAssignment(q.QueryRow(ctx, `INSERT INTO fleet_partner_route_assignments(id,organization_id,route_plan_id,membership_id,asset_id,response_deadline)
		VALUES($1,$2,$3,$4,NULLIF($5,''),$6) RETURNING `+routeAssignmentColumns, v.ID, v.OrganizationID, v.RoutePlanID, v.MembershipID, v.AssetID, v.ResponseDeadline))
}

// GetRouteAssignment reads the route's assignment, locked when lock is set.
func (r *Repository) GetRouteAssignment(ctx context.Context, q database.Querier, org, routeID string, lock bool) (models.RouteAssignment, error) {
	sql := `SELECT ` + routeAssignmentColumns + ` FROM fleet_partner_route_assignments WHERE organization_id=$1 AND route_plan_id=$2`
	if lock {
		sql += ` FOR UPDATE`
	}
	return scanRouteAssignment(r.q(q).QueryRow(ctx, sql, org, routeID))
}

// RouteForStop returns the route plan that owns a stop.
func (r *Repository) RouteForStop(ctx context.Context, q database.Querier, org, stopID string) (string, error) {
	var id string
	err := r.q(q).QueryRow(ctx, `SELECT rs.route_plan_id FROM fleet_partner_route_stops rs JOIN fleet_partner_route_plans rp ON rp.id=rs.route_plan_id
		WHERE rp.organization_id=$1 AND rs.id=$2`, org, stopID).Scan(&id)
	return id, noRows(err)
}

// UnacceptedStopAssignments counts the route's current stop assignments not
// yet accepted (or beyond), ignoring superseded ones.
func (r *Repository) UnacceptedStopAssignments(ctx context.Context, q database.Querier, org, routeID string) (int, error) {
	var n int
	err := r.q(q).QueryRow(ctx, `SELECT count(*) FROM fleet_partner_private_assignments pa
		JOIN fleet_partner_route_stops rs ON rs.id=pa.route_stop_id
		WHERE pa.organization_id=$1 AND rs.route_plan_id=$2 AND pa.replacement_assignment_id IS NULL
		AND pa.status NOT IN ('ACCEPTED','READY_FOR_EXECUTION','IN_PROGRESS','COMPLETED','CANCELLED')`, org, routeID).Scan(&n)
	return n, err
}

// SetRouteAssignmentStatus moves the assignment and returns the new version.
func (r *Repository) SetRouteAssignmentStatus(ctx context.Context, q database.Querier, org, id, status string, at time.Time) (int64, error) {
	var version int64
	err := q.QueryRow(ctx, `UPDATE fleet_partner_route_assignments SET status=$3,
		accepted_at=CASE WHEN $3='ACCEPTED' THEN $4 ELSE accepted_at END,
		declined_at=CASE WHEN $3 IN ('DECLINED','EXPIRED') THEN $4 ELSE declined_at END,
		version=version+1,updated_at=now() WHERE organization_id=$1 AND id=$2 RETURNING version`, org, id, status, at).Scan(&version)
	return version, noRows(err)
}
