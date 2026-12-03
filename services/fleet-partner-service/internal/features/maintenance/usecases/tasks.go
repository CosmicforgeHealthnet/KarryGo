package usecases

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/maintenance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// Work order tasks (spec 57.5 work_order_tasks): an ordered checklist that
// gates work order completion.

func openForTasks(status string) bool {
	return status != "COMPLETED" && status != "CANCELLED"
}

// AddTask appends a task to a work order that is still open.
func (s *Service) AddTask(ctx context.Context, t tenant.Context, workOrderID string, in models.TaskInput) (models.WorkOrderTask, error) {
	if e := s.gate(s.o.Flags.Maintenance, true); e != nil {
		return models.WorkOrderTask{}, e
	}
	in.Description = strings.TrimSpace(in.Description)
	if in.Description == "" || len(in.Description) > 1000 || in.LabourMinutes < 0 {
		return models.WorkOrderTask{}, apperrors.Validation("A task needs a description (up to 1000 characters) and non-negative labour minutes.",
			[]apperrors.FieldViolation{{Field: "description", Message: "Required."}})
	}
	if _, e := s.GetWorkOrder(ctx, t, workOrderID); e != nil {
		return models.WorkOrderTask{}, e
	}
	var out models.WorkOrderTask
	e := s.tx(ctx, func(tx pgx.Tx) error {
		status, x := s.repo.LockWorkOrderStatus(ctx, tx, t.OrganizationID, workOrderID)
		if x != nil {
			return apperrors.NotFound("Resource not found.", x)
		}
		if !openForTasks(status) {
			return errorcodes.Conflict("work_order_closed", "Tasks cannot be added to a completed or cancelled work order.")
		}
		if out, x = s.repo.InsertTask(ctx, tx, ids.New("wot"), t.OrganizationID, workOrderID, in.Description, in.LabourMinutes, t.ActorID); x != nil {
			return x
		}
		return s.record(ctx, tx, t, "work_order_task.added.v1", "work_order", workOrderID, int64(out.SequenceNo), out)
	})
	return out, e
}

// ListTasks lists a visible work order's tasks.
func (s *Service) ListTasks(ctx context.Context, t tenant.Context, workOrderID string) ([]models.WorkOrderTask, error) {
	if _, e := s.GetWorkOrder(ctx, t, workOrderID); e != nil {
		return nil, e
	}
	return s.repo.ListTasks(ctx, t.OrganizationID, workOrderID)
}

// CompleteTask records a pending task as DONE or SKIPPED (with a note).
func (s *Service) CompleteTask(ctx context.Context, t tenant.Context, workOrderID, taskID string, in models.TaskInput) (models.WorkOrderTask, error) {
	if e := s.gate(s.o.Flags.Maintenance, true); e != nil {
		return models.WorkOrderTask{}, e
	}
	status := strings.ToUpper(strings.TrimSpace(in.Status))
	if status == "" {
		status = "DONE"
	}
	in.ResultNote = strings.TrimSpace(in.ResultNote)
	if (status != "DONE" && status != "SKIPPED") || (status == "SKIPPED" && in.ResultNote == "") || in.LabourMinutes < 0 {
		return models.WorkOrderTask{}, apperrors.Validation("status must be DONE or SKIPPED; a skipped task needs a result note.",
			[]apperrors.FieldViolation{{Field: "status", Message: "DONE or SKIPPED."}})
	}
	if _, e := s.GetWorkOrder(ctx, t, workOrderID); e != nil {
		return models.WorkOrderTask{}, e
	}
	var out models.WorkOrderTask
	e := s.tx(ctx, func(tx pgx.Tx) error {
		woStatus, x := s.repo.LockWorkOrderStatus(ctx, tx, t.OrganizationID, workOrderID)
		if x != nil {
			return apperrors.NotFound("Resource not found.", x)
		}
		if !openForTasks(woStatus) {
			return errorcodes.Conflict("work_order_closed", "The work order is already completed or cancelled.")
		}
		out, x = s.repo.CompleteTask(ctx, tx, t.OrganizationID, workOrderID, taskID, status, in.ResultNote, in.LabourMinutes, t.ActorID)
		if errors.Is(x, pgx.ErrNoRows) {
			return errorcodes.Conflict("work_order_task_not_pending", "The task does not exist or is already finished.")
		} else if x != nil {
			return x
		}
		return s.record(ctx, tx, t, "work_order_task.completed.v1", "work_order", workOrderID, int64(out.SequenceNo), out)
	})
	return out, e
}
