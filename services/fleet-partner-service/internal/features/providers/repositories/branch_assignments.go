package repositories

import (
	"context"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// Provider branch placements (spec 57.2 provider_branch_assignments). Every
// method takes the caller's querier so the placement change, the
// membership home_branch_id sync, the audit row and the outbox event commit
// together.

const branchAssignmentColumns = `id, organization_id, membership_id, branch_id, starts_at, ends_at, is_primary, created_by, created_at`

func scanBranchAssignment(row pgx.Row) (models.BranchAssignment, error) {
	var v models.BranchAssignment
	err := row.Scan(&v.ID, &v.OrganizationID, &v.MembershipID, &v.BranchID, &v.StartsAt, &v.EndsAt,
		&v.IsPrimary, &v.CreatedBy, &v.CreatedAt)
	return v, err
}

// ActiveBranchAssignments lists the membership's open placements, primary first.
func (r *Repository) ActiveBranchAssignments(ctx context.Context, q database.Querier, organizationID, membershipID string) ([]models.BranchAssignment, error) {
	if q == nil {
		q = r.db
	}
	rows, err := q.Query(ctx, `SELECT `+branchAssignmentColumns+`
		FROM fleet_partner_provider_branch_assignments
		WHERE organization_id = $1 AND membership_id = $2 AND ends_at IS NULL
		ORDER BY is_primary DESC, starts_at, id`, organizationID, membershipID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.BranchAssignment{}
	for rows.Next() {
		v, err := scanBranchAssignment(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return out, rows.Err()
}

// InsertBranchAssignment opens a placement.
func (r *Repository) InsertBranchAssignment(ctx context.Context, q database.Querier, v *models.BranchAssignment) error {
	if v.ID == "" {
		v.ID = ids.New("pba")
	}
	return q.QueryRow(ctx, `INSERT INTO fleet_partner_provider_branch_assignments
		(id, organization_id, membership_id, branch_id, starts_at, is_primary, created_by)
		VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING created_at`,
		v.ID, v.OrganizationID, v.MembershipID, v.BranchID, v.StartsAt, v.IsPrimary, v.CreatedBy).Scan(&v.CreatedAt)
}

// EndBranchAssignment closes one open placement.
func (r *Repository) EndBranchAssignment(ctx context.Context, q database.Querier, organizationID, id string, at time.Time) error {
	tag, err := q.Exec(ctx, `UPDATE fleet_partner_provider_branch_assignments SET ends_at = GREATEST($3, starts_at)
		WHERE organization_id = $1 AND id = $2 AND ends_at IS NULL`, organizationID, id, at)
	if err != nil {
		return fmt.Errorf("providers: end branch assignment: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return nil
}

// SetHomeBranch keeps the membership's home_branch_id equal to the active
// primary placement and bumps the membership version.
func (r *Repository) SetHomeBranch(ctx context.Context, q database.Querier, organizationID, membershipID string, branchID *string) (int64, error) {
	var version int64
	err := q.QueryRow(ctx, `UPDATE fleet_partner_organization_provider_memberships
		SET home_branch_id = $3, version = version + 1, updated_at = now()
		WHERE organization_id = $1 AND id = $2 RETURNING version`, organizationID, membershipID, branchID).Scan(&version)
	return version, err
}
