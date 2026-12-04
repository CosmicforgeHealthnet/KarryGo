package repositories

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/fieldcrypto"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// QueuePrivacyExecution marks an approved EXPORT/ERASURE for the worker.
func (r *Repository) QueuePrivacyExecution(ctx context.Context, q database.Querier, organizationID, id string) error {
	_, err := r.q(q).Exec(ctx, `UPDATE fleet_partner_privacy_requests SET execution_status='QUEUED', execution_available_at=now(),
		execution_error='', updated_at=now() WHERE organization_id=$1 AND id=$2 AND status='APPROVED'`, organizationID, id)
	return err
}

// ClaimPrivacyExecutions leases up to limit runnable requests: queued ones
// that are due, and running ones whose lease expired (a crashed worker).
func (r *Repository) ClaimPrivacyExecutions(ctx context.Context, lease time.Duration, limit int) ([]models.ClaimedPrivacyRequest, error) {
	rows, err := r.pool.Query(ctx, `UPDATE fleet_partner_privacy_requests p SET execution_status='RUNNING',
		execution_lease_expires_at=now() + make_interval(secs => $1), execution_attempts=execution_attempts+1, updated_at=now()
		WHERE p.id IN (SELECT id FROM fleet_partner_privacy_requests
			WHERE status='APPROVED' AND ((execution_status='QUEUED' AND COALESCE(execution_available_at, now()) <= now())
			   OR (execution_status='RUNNING' AND execution_lease_expires_at < now()))
			ORDER BY due_at, id LIMIT $2 FOR UPDATE SKIP LOCKED)
		RETURNING p.id, p.organization_id, p.request_type, p.subject_type, p.subject_reference, p.execution_attempts, p.version`,
		lease.Seconds(), limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []models.ClaimedPrivacyRequest
	for rows.Next() {
		var c models.ClaimedPrivacyRequest
		if err := rows.Scan(&c.ID, &c.OrganizationID, &c.RequestType, &c.SubjectType, &c.SubjectReference, &c.Attempts, &c.Version); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

// SubjectActive reports whether the subject still has a live relationship
// with the organization (an active provider membership or staff user), in
// which case their operational identifiers are retained.
func (r *Repository) SubjectActive(ctx context.Context, q database.Querier, organizationID, subjectType, reference string) (bool, error) {
	var query string
	switch subjectType {
	case "PROVIDER":
		query = `SELECT EXISTS(SELECT 1 FROM fleet_partner_organization_provider_memberships WHERE organization_id=$1 AND id=$2 AND status IN('ACTIVE','SUSPENDED','PENDING_SETUP','ENDING'))`
	case "ORGANIZATION_USER":
		query = `SELECT EXISTS(SELECT 1 FROM fleet_partner_organization_users WHERE organization_id=$1 AND id=$2 AND status IN('ACTIVE','SUSPENDED','INVITED'))`
	default:
		return false, nil
	}
	var active bool
	err := r.q(q).QueryRow(ctx, query, organizationID, reference).Scan(&active)
	return active, err
}

// CollectSubjectData reads every exportable field of the subject, up to max
// rows, tenant-scoped. Values are rendered as text; NULLs are skipped.
func (r *Repository) CollectSubjectData(ctx context.Context, organizationID, subjectType, reference string, max int) ([]models.SubjectDataRow, error) {
	var out []models.SubjectDataRow
	for _, t := range models.TargetsFor(subjectType) {
		query := fmt.Sprintf(`SELECT id, to_jsonb(x) - 'id' FROM (SELECT id, %s FROM %s WHERE organization_id=$1 AND %s=$2 ORDER BY id LIMIT $3) x`,
			strings.Join(t.ExportColumns, ","), t.Table, t.SubjectColumn)
		rows, err := r.pool.Query(ctx, query, organizationID, reference, max)
		if err != nil {
			return nil, fmt.Errorf("governance: collect %s: %w", t.Table, err)
		}
		for rows.Next() {
			var id string
			var raw []byte
			if err := rows.Scan(&id, &raw); err != nil {
				rows.Close()
				return nil, err
			}
			var fields map[string]any
			_ = json.Unmarshal(raw, &fields)
			for _, column := range t.ExportColumns {
				if v, ok := fields[column]; ok && v != nil {
					// Sealed personal columns (spec 64.4, X2) are opened for the
					// subject's own export; legacy plaintext passes through.
					value, err := fieldcrypto.OpenText(ctx, t.Table+"."+column, fmt.Sprint(v))
					if err != nil {
						rows.Close()
						return nil, fmt.Errorf("governance: open %s.%s: %w", t.Table, column, err)
					}
					out = append(out, models.SubjectDataRow{Category: t.Category, RecordID: id, Field: column, Value: value})
				}
			}
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return nil, err
		}
	}
	return out, nil
}

// EraseTarget rewrites up to limit not-yet-erased rows of one target and
// returns their ids.
func (r *Repository) EraseTarget(ctx context.Context, tx pgx.Tx, organizationID string, t models.PrivacyTarget, reference string, limit int) ([]string, error) {
	sets := make([]string, len(t.Erase))
	differs := make([]string, len(t.Erase))
	for i, f := range t.Erase {
		sets[i] = f.Field + " = " + f.Expression
		differs[i] = f.Field + " IS DISTINCT FROM " + f.Expression
	}
	// Every target table carries updated_at.
	setUpdated := ", updated_at = now()"
	query := fmt.Sprintf(`UPDATE %s SET %s%s WHERE id IN (SELECT id FROM %s WHERE organization_id=$1 AND %s=$2 AND (%s) ORDER BY id LIMIT $3 FOR UPDATE) RETURNING id`,
		t.Table, strings.Join(sets, ", "), setUpdated, t.Table, t.SubjectColumn, strings.Join(differs, " OR "))
	rows, err := tx.Query(ctx, query, organizationID, reference, limit)
	if err != nil {
		return nil, fmt.Errorf("governance: erase %s: %w", t.Table, err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// InsertErasureActions records field outcomes of an erasure.
func (r *Repository) InsertErasureActions(ctx context.Context, tx pgx.Tx, organizationID, requestID string, actions []models.ErasureAction) error {
	for _, a := range actions {
		if _, err := tx.Exec(ctx, `INSERT INTO fleet_partner_privacy_erasure_actions
			(id,organization_id,privacy_request_id,target_table,target_field,record_id,retention_class,action,reason)
			VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)`, ids.New("pea"), organizationID, requestID, a.Table, a.Field, a.RecordID,
			a.RetentionClass, a.Action, a.Reason); err != nil {
			return err
		}
	}
	return nil
}

// ErasureActionCounts summarises recorded actions per action and table.
func (r *Repository) ErasureActionCounts(ctx context.Context, q database.Querier, organizationID, requestID string) (map[string]map[string]int, error) {
	rows, err := r.q(q).Query(ctx, `SELECT action, target_table, count(*) FROM fleet_partner_privacy_erasure_actions
		WHERE organization_id=$1 AND privacy_request_id=$2 GROUP BY action, target_table`, organizationID, requestID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]map[string]int{}
	for rows.Next() {
		var action, table string
		var n int
		if err := rows.Scan(&action, &table, &n); err != nil {
			return nil, err
		}
		if out[action] == nil {
			out[action] = map[string]int{}
		}
		out[action][table] = n
	}
	return out, rows.Err()
}

// CompleteExecution completes an executed request with its generated report.
func (r *Repository) CompleteExecution(ctx context.Context, tx pgx.Tx, organizationID, id string, report []byte, exportJobID string) (int64, error) {
	var v int64
	err := tx.QueryRow(ctx, `UPDATE fleet_partner_privacy_requests SET status='COMPLETED', completion_report=$3,
		completion_source='EXECUTION', execution_status='SUCCEEDED', execution_error='', execution_lease_expires_at=NULL,
		export_job_id=NULLIF($4,''), completed_by='privacy-worker', completed_at=now(), version=version+1, updated_at=now()
		WHERE organization_id=$1 AND id=$2 AND status='APPROVED' RETURNING version`, organizationID, id, report, exportJobID).Scan(&v)
	return v, err
}

// RequeueExecution makes a request runnable again (more batches to erase, or
// a retry after a transient failure at retryAt).
func (r *Repository) RequeueExecution(ctx context.Context, organizationID, id, errorCode string, retryAt time.Time) error {
	_, err := r.pool.Exec(ctx, `UPDATE fleet_partner_privacy_requests SET execution_status='QUEUED', execution_available_at=$3,
		execution_error=$4, execution_lease_expires_at=NULL, updated_at=now() WHERE organization_id=$1 AND id=$2 AND status='APPROVED'`,
		organizationID, id, retryAt, errorCode)
	return err
}

// FailExecution records a final execution failure; the request stays
// APPROVED so an operator can re-queue it or complete it manually.
func (r *Repository) FailExecution(ctx context.Context, tx pgx.Tx, organizationID, id, errorCode string) (int64, error) {
	var v int64
	err := tx.QueryRow(ctx, `UPDATE fleet_partner_privacy_requests SET execution_status='FAILED', execution_error=$3,
		execution_lease_expires_at=NULL, version=version+1, updated_at=now()
		WHERE organization_id=$1 AND id=$2 AND status='APPROVED' RETURNING version`, organizationID, id, errorCode).Scan(&v)
	return v, err
}

// RestrictedNote is one sealed restricted-tier note.
type RestrictedNote struct {
	ID, MembershipID, Category, Sealed, CreatedBy string
	CreatedAt                                     time.Time
	ErasedAt                                      *time.Time
}

// InsertRestrictedNote stores a sealed note for a membership of the
// organization; false means the membership is not the organization's.
func (r *Repository) InsertRestrictedNote(ctx context.Context, q database.Querier, organizationID, membershipID, category, sealed, actor string) (RestrictedNote, bool, error) {
	n := RestrictedNote{ID: ids.New("rnt"), MembershipID: membershipID, Category: category, Sealed: sealed, CreatedBy: actor}
	err := r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_workforce_restricted_notes(id,organization_id,membership_id,category,note_sealed,created_by)
		SELECT $1,$2,$3,$4,$5,$6 WHERE EXISTS(SELECT 1 FROM fleet_partner_organization_provider_memberships WHERE organization_id=$2 AND id=$3)
		RETURNING created_at`, n.ID, organizationID, membershipID, category, sealed, actor).Scan(&n.CreatedAt)
	if err == pgx.ErrNoRows {
		return n, false, nil
	}
	return n, err == nil, err
}

// ListRestrictedNotes lists a membership's restricted notes, newest first.
func (r *Repository) ListRestrictedNotes(ctx context.Context, q database.Querier, organizationID, membershipID string) ([]RestrictedNote, error) {
	rows, err := r.q(q).Query(ctx, `SELECT id,membership_id,category,COALESCE(note_sealed,''),created_by,created_at,erased_at
		FROM fleet_partner_workforce_restricted_notes WHERE organization_id=$1 AND membership_id=$2 ORDER BY created_at DESC, id DESC LIMIT 500`,
		organizationID, membershipID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []RestrictedNote
	for rows.Next() {
		var n RestrictedNote
		if err := rows.Scan(&n.ID, &n.MembershipID, &n.Category, &n.Sealed, &n.CreatedBy, &n.CreatedAt, &n.ErasedAt); err != nil {
			return nil, err
		}
		out = append(out, n)
	}
	return out, rows.Err()
}

// EraseMedicalNotes clears the content of up to limit MEDICAL notes of a
// membership and returns their ids. SAFETY notes are never touched.
func (r *Repository) EraseMedicalNotes(ctx context.Context, tx pgx.Tx, organizationID, membershipID, reason string, limit int) ([]string, error) {
	rows, err := tx.Query(ctx, `UPDATE fleet_partner_workforce_restricted_notes SET note_sealed=NULL, erased_at=now(), erased_reason=$3
		WHERE id IN (SELECT id FROM fleet_partner_workforce_restricted_notes WHERE organization_id=$1 AND membership_id=$2
			AND category='MEDICAL' AND erased_at IS NULL ORDER BY id LIMIT $4 FOR UPDATE) RETURNING id`, organizationID, membershipID, reason, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// SafetyNoteIDs lists the membership's SAFETY notes (retained on erasure).
func (r *Repository) SafetyNoteIDs(ctx context.Context, q database.Querier, organizationID, membershipID string) ([]string, error) {
	rows, err := r.q(q).Query(ctx, `SELECT id FROM fleet_partner_workforce_restricted_notes WHERE organization_id=$1 AND membership_id=$2 AND category='SAFETY' ORDER BY id`, organizationID, membershipID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

// DepartedMembership is an ended membership awaiting minimisation.
type DepartedMembership struct {
	ID, OrganizationID string
	RemovedAt          time.Time
}

// DepartedMemberships lists REMOVED memberships not yet minimised whose
// removal is older than floor (the platform minimum retention).
func (r *Repository) DepartedMemberships(ctx context.Context, floor time.Time, limit int) ([]DepartedMembership, error) {
	rows, err := r.pool.Query(ctx, `SELECT id, organization_id, removed_at FROM fleet_partner_organization_provider_memberships
		WHERE status='REMOVED' AND removed_at IS NOT NULL AND removed_at < $1 AND personal_data_minimised_at IS NULL
		ORDER BY removed_at, id LIMIT $2`, floor, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []DepartedMembership
	for rows.Next() {
		var d DepartedMembership
		if err := rows.Scan(&d.ID, &d.OrganizationID, &d.RemovedAt); err != nil {
			return nil, err
		}
		out = append(out, d)
	}
	return out, rows.Err()
}

// MarkMinimised records the minimisation; false means another worker (or a
// reactivation) got there first.
func (r *Repository) MarkMinimised(ctx context.Context, tx pgx.Tx, organizationID, membershipID string) (bool, error) {
	tag, err := tx.Exec(ctx, `UPDATE fleet_partner_organization_provider_memberships SET personal_data_minimised_at=now()
		WHERE organization_id=$1 AND id=$2 AND status='REMOVED' AND personal_data_minimised_at IS NULL`, organizationID, membershipID)
	return tag.RowsAffected() == 1, err
}
