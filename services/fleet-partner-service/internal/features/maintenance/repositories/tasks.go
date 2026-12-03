package repositories

import (
	"context"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/models"
)

const taskColumns = `id,organization_id,work_order_id,sequence_no,description,status,labour_minutes,result_note,completed_by,completed_at,created_at`

func scanTask(row pgx.Row) (models.WorkOrderTask, error) {
	var v models.WorkOrderTask
	err := row.Scan(&v.ID, &v.OrganizationID, &v.WorkOrderID, &v.SequenceNo, &v.Description, &v.Status,
		&v.LabourMinutes, &v.ResultNote, &v.CompletedBy, &v.CompletedAt, &v.CreatedAt)
	return v, err
}

// InsertTask appends the next task. The caller holds the work order row
// lock, so the sequence number cannot race.
func (r *Repository) InsertTask(ctx context.Context, q database.Querier, id, org, workOrderID, description string, labour int, actor string) (models.WorkOrderTask, error) {
	return scanTask(r.q(q).QueryRow(ctx, `INSERT INTO fleet_partner_work_order_tasks(id,organization_id,work_order_id,sequence_no,description,labour_minutes,created_by)
		SELECT $1,$2,$3,COALESCE(max(sequence_no),0)+1,$4,$5,$6 FROM fleet_partner_work_order_tasks WHERE work_order_id=$3
		RETURNING `+taskColumns, id, org, workOrderID, description, labour, actor))
}

// ListTasks lists a work order's tasks in sequence.
func (r *Repository) ListTasks(ctx context.Context, org, workOrderID string) ([]models.WorkOrderTask, error) {
	rows, err := r.db.Query(ctx, `SELECT `+taskColumns+` FROM fleet_partner_work_order_tasks WHERE organization_id=$1 AND work_order_id=$2 ORDER BY sequence_no`, org, workOrderID)
	if err != nil {
		return nil, err
	}
	return collect(rows, scanTask)
}

// CompleteTask records a pending task's result; pgx.ErrNoRows when the task
// is missing or already finished.
func (r *Repository) CompleteTask(ctx context.Context, q database.Querier, org, workOrderID, id, status, note string, labour int, actor string) (models.WorkOrderTask, error) {
	return scanTask(r.q(q).QueryRow(ctx, `UPDATE fleet_partner_work_order_tasks SET status=$4,result_note=$5,
		labour_minutes=CASE WHEN $6>0 THEN $6 ELSE labour_minutes END,completed_by=$7,completed_at=now()
		WHERE organization_id=$1 AND work_order_id=$2 AND id=$3 AND status='PENDING' RETURNING `+taskColumns,
		org, workOrderID, id, status, note, labour, actor))
}

// OpenTaskCount counts a work order's pending tasks.
func (r *Repository) OpenTaskCount(ctx context.Context, q database.Querier, org, workOrderID string) (int, error) {
	var n int
	err := r.q(q).QueryRow(ctx, `SELECT count(*) FROM fleet_partner_work_order_tasks WHERE organization_id=$1 AND work_order_id=$2 AND status='PENDING'`, org, workOrderID).Scan(&n)
	return n, err
}

// LockWorkOrderStatus locks a work order row and returns its status.
func (r *Repository) LockWorkOrderStatus(ctx context.Context, q database.Querier, org, id string) (string, error) {
	var status string
	err := r.q(q).QueryRow(ctx, `SELECT status FROM fleet_partner_work_orders WHERE organization_id=$1 AND id=$2 FOR UPDATE`, org, id).Scan(&status)
	return status, err
}
