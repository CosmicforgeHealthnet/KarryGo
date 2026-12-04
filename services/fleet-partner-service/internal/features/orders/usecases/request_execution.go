package usecases

import (
	"context"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/orders/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/concurrency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// RequestExecutionResult is the order and the execution operations behind it.
type RequestExecutionResult struct {
	Order      models.Order
	Executions []ExecutionStatus
}

// ExecutionStatus is one private execution operation's state.
type ExecutionStatus struct {
	ExecutionID      string `json:"executionId"`
	AssignmentID     string `json:"assignmentId"`
	ExecutionService string `json:"executionService"`
	Status           string `json:"status"`
}

// RequestExecution moves an ASSIGNED order to EXECUTION_REQUESTED (Section
// 58.5, POST /orders/{id}/request-execution).
//
// The execution request itself is the one private execution operation the
// provider's acceptance created for each assignment: it carries a unique
// idempotency key per assignment and is sent by the private execution
// worker through the private execution adapter to the owning execution
// service. This command never creates or re-sends a second request: an
// OUTCOME_UNKNOWN operation is resolved by the reconciliation pass reading
// the execution service back, never by a duplicate send. Replaying the
// command on an order already past ASSIGNED answers with the current state.
func (s *Service) RequestExecution(ctx context.Context, t tenant.Context, orderID string, expectedVersion int64) (RequestExecutionResult, error) {
	if err := s.requireWritable(); err != nil {
		return RequestExecutionResult{}, err
	}
	if expectedVersion <= 0 {
		return RequestExecutionResult{}, apperrors.BadRequest("Provide the expected version via If-Match or expectedVersion.", nil)
	}
	var result RequestExecutionResult
	err := s.withTx(ctx, func(tx pgx.Tx) error {
		order, err := s.lockOrder(ctx, tx, t, orderID)
		if err != nil {
			return err
		}
		executions, err := s.opts.Repository.ExecutionsForOrder(ctx, tx, t.OrganizationID, orderID)
		if err != nil {
			return err
		}
		for _, e := range executions {
			result.Executions = append(result.Executions, ExecutionStatus{ExecutionID: e.ID, AssignmentID: e.AssignmentID,
				ExecutionService: e.ExecutionService, Status: e.Status})
		}
		switch order.Status {
		case models.StatusExecutionRequested, models.StatusInProgress, models.StatusCompleted, models.StatusPartiallyCompleted:
			result.Order = order // idempotent replay
			return nil
		case models.StatusAssigned:
		default:
			return errorcodes.Conflict(errorcodes.OrderInvalidTransition,
				"Execution can be requested only for an order whose provider has accepted the work.")
		}
		if order.Version != expectedVersion {
			return concurrency.ErrVersionMismatch
		}
		if len(executions) == 0 {
			return errorcodes.Conflict(errorcodes.OrderInvalidTransition,
				"No accepted assignment has an execution request for this order yet.")
		}
		ids := make([]string, 0, len(executions))
		for _, e := range executions {
			if e.Status == "FAILED" || e.Status == "CANCELLED" {
				return errorcodes.Conflict(errorcodes.OrderInvalidTransition,
					"An execution request for this order failed or was cancelled; reassign or replay the private assignment.")
			}
			ids = append(ids, e.ID)
		}
		updated, err := s.opts.Repository.SetStatus(ctx, tx, t.OrganizationID, orderID, order.Version,
			models.StatusExecutionRequested, t.ActorID)
		if err != nil {
			return concurrency.AsConflict(translateVersionErr(err))
		}
		if err = s.opts.Repository.AppendHistory(ctx, tx, models.OrderHistory{
			OrganizationID: t.OrganizationID, OrderID: orderID, PreviousStatus: order.Status,
			NewStatus: updated.Status, ReasonCode: "execution_requested", ActorType: string(t.ActorType),
			ActorID: t.ActorID, CorrelationID: t.CorrelationID,
		}); err != nil {
			return err
		}
		entry := audit.EntryFromTenant(t, "orders.order.execution_requested", "private_order", orderID)
		entry.PreviousValues = map[string]any{"status": order.Status}
		entry.NewValues = map[string]any{"status": updated.Status, "executionIds": ids}
		if err = s.opts.Audit.Record(ctx, tx, entry); err != nil {
			return err
		}
		if s.opts.Events != nil {
			if err = s.opts.Events.Publish(ctx, tx, "organization.orders.order.execution_requested.v1", "private_order",
				orderID, updated.Version, t.OrganizationID, t.CorrelationID,
				map[string]any{"orderId": orderID, "previousStatus": order.Status, "status": updated.Status, "executionIds": ids}); err != nil {
				return err
			}
		}
		result.Order = updated
		return nil
	})
	if err != nil {
		return RequestExecutionResult{}, concurrency.AsConflict(err)
	}
	s.reindex(ctx, result.Order)
	return result, nil
}
