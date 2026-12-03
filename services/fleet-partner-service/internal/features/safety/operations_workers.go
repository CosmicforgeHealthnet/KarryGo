package safety

import (
	"context"
	"encoding/json"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/jobs"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

const JobSafetySweep = "section19.safety_sweep"

func (s *OperationsService) RegisterWorkers(w *jobs.Worker) {
	w.Register(JobSafetySweep, s.handleSafetySweep)
}
func (s *OperationsService) ScheduleMaintenance(ctx context.Context) error {
	if !s.o.Flags.Workers || s.o.Flags.KillSwitch {
		return nil
	}
	rows, e := s.o.Pool.Query(ctx, `SELECT id FROM fleet_partner_organizations WHERE status='ACTIVE'`)
	if e != nil {
		return e
	}
	defer rows.Close()
	for rows.Next() {
		var org string
		if e = rows.Scan(&org); e != nil {
			return e
		}
		_, e = s.o.Queue.Enqueue(ctx, s.o.Pool, jobs.EnqueueRequest{OrganizationID: org, JobType: JobSafetySweep, DedupeKey: "section19-safety:" + org + ":" + time.Now().UTC().Format("200601021504"), Payload: map[string]string{"organizationId": org}, MaxAttempts: 8})
		if e != nil {
			return e
		}
	}
	return rows.Err()
}
func (s *OperationsService) handleSafetySweep(ctx context.Context, j jobs.Job) error {
	var p struct {
		OrganizationID string `json:"organizationId"`
	}
	if e := json.Unmarshal(j.Payload, &p); e != nil {
		return e
	}
	if p.OrganizationID != j.OrganizationID {
		return jobs.ErrTenantMismatch
	}
	// Section 61.6 (W7): each action that becomes overdue announces
	// corrective_action.overdue in the same transaction.
	t := tenant.Context{OrganizationID: p.OrganizationID, ActorType: tenant.ActorTypeSystem, ActorID: "safety-sweep", CorrelationID: j.CorrelationID}
	return database.WithinTx(ctx, s.o.Pool, func(tx pgx.Tx) error {
		rows, e := tx.Query(ctx, `UPDATE fleet_partner_corrective_actions SET status='OVERDUE',version=version+1,updated_at=now() WHERE organization_id=$1 AND status IN('OPEN','IN_PROGRESS') AND due_at<now() RETURNING id,version`, p.OrganizationID)
		if e != nil {
			return e
		}
		type overdue struct {
			id      string
			version int64
		}
		var changed []overdue
		for rows.Next() {
			var o overdue
			if e = rows.Scan(&o.id, &o.version); e != nil {
				rows.Close()
				return e
			}
			changed = append(changed, o)
		}
		rows.Close()
		if e = rows.Err(); e != nil {
			return e
		}
		if s.o.Events == nil {
			return nil
		}
		for _, o := range changed {
			if e = s.o.Events.Publish(ctx, tx, "corrective_action.overdue.v1", "corrective_action", o.id, o.version, t.OrganizationID, t.CorrelationID,
				map[string]any{"correctiveActionId": o.id, "status": "OVERDUE"}); e != nil {
				return e
			}
		}
		return nil
	})
}
