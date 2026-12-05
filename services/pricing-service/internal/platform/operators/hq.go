package operators

import (
	"context"
	"errors"
	"strings"

	"github.com/google/uuid"
)

// HQCaller is the only service whose requests may carry a Centralized Admin
// (HQ) approval. HQ decides who may act on pricing and approves what needs
// approval; the admin bridge (admin-backoffice-service) forwards that decision.
const HQCaller = "admin-backoffice-service"

// ErrInvalidHQApproval refuses a malformed or misplaced HQ approval.
var ErrInvalidHQApproval = errors.New("operators: invalid HQ approval")

// HQApproval is the approval decided in HQ by a staff member other than the
// requester. When a bridge request carries one, HQ has authorized the actor,
// so pricing does not consult its operator register for that request. Pricing
// still runs its own process: state machine, four-eye rule, audit.
type HQApproval struct {
	ID       string
	Approver string
}

type hqKey struct{}

// WithHQApproval validates an HQ approval forwarded by caller for performedBy
// and returns a context carrying it. Both fields empty means "no HQ approval".
func WithHQApproval(ctx context.Context, caller, performedBy, approvalID, approverRef string) (context.Context, error) {
	approvalID, approverRef = strings.TrimSpace(approvalID), strings.TrimSpace(approverRef)
	if approvalID == "" && approverRef == "" {
		return ctx, nil
	}
	parsed, err := uuid.Parse(approvalID)
	if caller != HQCaller || err != nil || parsed.String() != approvalID || approverRef == "" || len(approverRef) > 128 ||
		strings.TrimSpace(performedBy) == "" || approverRef == strings.TrimSpace(performedBy) {
		return ctx, ErrInvalidHQApproval
	}
	return context.WithValue(ctx, hqKey{}, HQApproval{ID: approvalID, Approver: approverRef}), nil
}

// HQApprovalFrom returns the HQ approval carried by ctx, if any.
func HQApprovalFrom(ctx context.Context) (HQApproval, bool) {
	value, ok := ctx.Value(hqKey{}).(HQApproval)
	return value, ok
}
