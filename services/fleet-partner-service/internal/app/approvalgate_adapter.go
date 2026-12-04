package app

import (
	"context"
	"errors"

	approvalusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/approvals/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/approvalgate"
)

// approvalGateAdapter binds the feature-neutral approvalgate.Port (Section 58
// lifecycle approvals: asset retirement, work orders, invoices) to the WP9
// approval framework.
type approvalGateAdapter struct{ service *approvalusecases.Service }

// NewApprovalGate returns the approvalgate.Port over the approval service.
func NewApprovalGate(service *approvalusecases.Service) approvalgate.Port {
	return approvalGateAdapter{service: service}
}

func (a approvalGateAdapter) Request(ctx context.Context, input approvalgate.RequestInput) (string, error) {
	if a.service == nil {
		return "", errors.New("approval framework is not configured")
	}
	result, err := a.service.Request(ctx, approvalusecases.RequestInput{
		Actor: approvalusecases.Actor{OrganizationID: input.OrganizationID,
			OrganizationUserID: input.OrganizationUserID, BranchID: input.BranchID,
			ActorType: "ORGANIZATION_USER", ActorID: input.OrganizationUserID},
		ResourceType: input.ResourceType, ResourceID: input.ResourceID, Action: input.Action,
		OperationType: input.OperationType, Payload: input.Payload,
		ExpectedSubjectVersion: input.ExpectedSubjectVersion,
		IdempotencyKey:         input.IdempotencyKey, CorrelationID: input.CorrelationID,
	})
	if err != nil {
		return "", err
	}
	if result == nil || result.Request == nil {
		return "", errors.New("approval framework returned no request")
	}
	return result.Request.ID, nil
}

func (a approvalGateAdapter) RequireApproved(ctx context.Context, organizationID, requestID string, payload map[string]any) error {
	if a.service == nil {
		return errors.New("approval framework is not configured")
	}
	_, err := a.service.RequireApproved(ctx, organizationID, requestID, payload)
	return err
}
