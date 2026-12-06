package production

import (
	"context"
	"errors"

	"cosmicforge/logistics/shared/go/apperrors"
	"github.com/jackc/pgx/v5"
)

// CancelVendorOrderSystem closes unfinished kitchen work only after Orders has
// committed cancellation/rejection. It preserves quantities and readiness
// evidence: cancelling a sale does not invent waste or undo completed work.
func (s *Service) CancelVendorOrderSystem(ctx context.Context, vendorOrderID string) error {
	if s == nil || s.db == nil {
		return apperrors.Unavailable("Production is not available.", nil)
	}
	tx, err := s.db.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	var business, branch, orderStatus string
	if err = tx.QueryRow(ctx, `SELECT business_id,branch_id,status FROM commerce_vendor_orders WHERE id=$1 FOR UPDATE`, vendorOrderID).Scan(&business, &branch, &orderStatus); err != nil {
		return err
	}
	if orderStatus != "CANCELLED" && orderStatus != "REJECTED" {
		return nil
	}
	rows, err := tx.Query(ctx, `SELECT id,status,version FROM production_jobs WHERE business_id=$1 AND source_type='EXTERNAL_ORDER' AND source_ref=$2 AND branch_id=$3 AND status NOT IN ('COMPLETED','CANCELLED') ORDER BY id FOR UPDATE`, business, vendorOrderID, branch)
	if err != nil {
		return err
	}
	type job struct {
		id, status string
		version    int64
	}
	var jobs []job
	for rows.Next() {
		var j job
		if err = rows.Scan(&j.id, &j.status, &j.version); err != nil {
			rows.Close()
			return err
		}
		jobs = append(jobs, j)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return err
	}
	actor := Actor{VendorID: business, CommandRef: "order-terminal:" + vendorOrderID}
	for _, j := range jobs {
		if _, err = tx.Exec(ctx, `UPDATE production_jobs SET status='CANCELLED',blocked_reason='',version=version+1,updated_at=now() WHERE business_id=$1 AND id=$2`, business, j.id); err != nil {
			return err
		}
		reason := "Source vendor order " + orderStatus
		if _, err = tx.Exec(ctx, `INSERT INTO production_job_events(id,business_id,job_id,event_type,from_status,to_status,note,actor_id) VALUES($1,$2,$3,'CANCELLED',$4,'CANCELLED',$5,'')`, newID("pje_"), business, j.id, j.status, reason); err != nil {
			return err
		}
		if err = s.RecordMutation(ctx, tx, actor, "production.job.cancelled", "production.job.cancelled", "production_job", j.id, branch, j.version+1, map[string]any{"status": j.status}, map[string]any{"status": "CANCELLED"}, map[string]any{"status": "CANCELLED", "vendor_order_id": vendorOrderID, "source_order_status": orderStatus}, reason); err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}

// RecoverCancelledVendorOrders repairs a crash between the order lifecycle
// commit and its Production handoff, including jobs created by older versions.
func (s *Service) RecoverCancelledVendorOrders(ctx context.Context, limit int) (int, error) {
	if s == nil || s.db == nil {
		return 0, apperrors.Unavailable("Production is not available.", nil)
	}
	if limit <= 0 || limit > 500 {
		limit = 100
	}
	rows, err := s.db.Query(ctx, `SELECT DISTINCT v.id FROM commerce_vendor_orders v JOIN production_jobs j ON j.business_id=v.business_id AND j.branch_id=v.branch_id AND j.source_type='EXTERNAL_ORDER' AND j.source_ref=v.id WHERE v.status IN ('CANCELLED','REJECTED') AND j.status NOT IN ('COMPLETED','CANCELLED') ORDER BY v.id LIMIT $1`, limit)
	if err != nil {
		return 0, err
	}
	var ids []string
	for rows.Next() {
		var id string
		if err = rows.Scan(&id); err != nil {
			rows.Close()
			return 0, err
		}
		ids = append(ids, id)
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return 0, err
	}
	for i, id := range ids {
		if err = s.CancelVendorOrderSystem(ctx, id); err != nil {
			return i, err
		}
	}
	return len(ids), nil
}

// Lock source order before job, matching activation/cancellation lock order.
// The source check also closes the post-order-commit/pre-recovery race.
func (s *Service) requireJobRunnableTx(ctx context.Context, tx pgx.Tx, businessID, jobID string) error {
	var source string
	var ref *string
	if err := tx.QueryRow(ctx, `SELECT source_type,source_ref FROM production_jobs WHERE business_id=$1 AND id=$2`, businessID, jobID).Scan(&source, &ref); err != nil {
		return err
	}
	if source == "EXTERNAL_ORDER" && ref != nil {
		var status string
		if err := tx.QueryRow(ctx, `SELECT status FROM commerce_vendor_orders WHERE business_id=$1 AND id=$2 FOR UPDATE`, businessID, *ref).Scan(&status); err != nil {
			// Staff can also create jobs with external references outside
			// Commerce. Only an existing authoritative order gates this job.
			if !errors.Is(err, pgx.ErrNoRows) {
				return err
			}
		}
		if status == "CANCELLED" || status == "REJECTED" {
			return coded(apperrors.Conflict("The source order has been cancelled or rejected.", nil), CodeInvalidTransition)
		}
	}
	var status string
	if err := tx.QueryRow(ctx, `SELECT status FROM production_jobs WHERE business_id=$1 AND id=$2 FOR UPDATE`, businessID, jobID).Scan(&status); err != nil {
		return err
	}
	if status == "COMPLETED" || status == "CANCELLED" {
		return coded(apperrors.Conflict("This production job is closed.", nil), CodeInvalidTransition)
	}
	return nil
}
