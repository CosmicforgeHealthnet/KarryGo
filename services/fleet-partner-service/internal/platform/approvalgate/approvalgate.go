// Package approvalgate is the narrow, feature-neutral port through which a
// lifecycle command asks the WP9 approval framework (internal/features/
// approvals) for a decision. Features depend on this port; the composition
// root binds it to the approval service, so no feature grows its own
// approval framework and none imports another feature.
package approvalgate

import "context"

// RequestInput raises an approval request for one controlled action.
type RequestInput struct {
	OrganizationID         string
	OrganizationUserID     string
	BranchID               string
	ResourceType           string
	ResourceID             string
	Action                 string
	OperationType          string
	Payload                map[string]any
	ExpectedSubjectVersion int64
	IdempotencyKey         string
	CorrelationID          string
}

// Port is implemented by the composition root over the approval service.
type Port interface {
	// Request raises (or replays) an approval request and returns its id.
	Request(ctx context.Context, input RequestInput) (string, error)
	// RequireApproved fails unless the request is approved, unexpired and
	// was raised for exactly this payload.
	RequireApproved(ctx context.Context, organizationID, requestID string, payload map[string]any) error
}
