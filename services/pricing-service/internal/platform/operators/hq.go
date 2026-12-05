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

// HQApproval is an optional approval decided in HQ by a staff member other
// than the requester. Since the owner decision of 2026-12-05 no second approval
// is required: every request from the admin bridge is authorized by HQ (the
// staff member holds the Centralized Admin permission), so pricing does not
// consult its operator register for it. Pricing still runs its own process:
// state machine, four-eye rule (pricing_reject_self_approval), audit.
type HQApproval struct {
	ID       string
	Approver string
}

type hqKey struct{}
type hqAuthorityKey struct{}

// WithHQApproval validates an HQ approval forwarded by caller for performedBy
// and returns a context carrying it. Both fields empty means "no HQ approval";
// a request from the admin bridge is then still HQ-authorized (see HQAuthorized).
func WithHQApproval(ctx context.Context, caller, performedBy, approvalID, approverRef string) (context.Context, error) {
	approvalID, approverRef = strings.TrimSpace(approvalID), strings.TrimSpace(approverRef)
	if approvalID == "" && approverRef == "" {
		if caller == HQCaller {
			ctx = context.WithValue(ctx, hqAuthorityKey{}, true)
		}
		return ctx, nil
	}
	parsed, err := uuid.Parse(approvalID)
	if caller != HQCaller || err != nil || parsed.String() != approvalID || approverRef == "" || len(approverRef) > 128 ||
		strings.TrimSpace(performedBy) == "" || approverRef == strings.TrimSpace(performedBy) {
		return ctx, ErrInvalidHQApproval
	}
	ctx = context.WithValue(ctx, hqAuthorityKey{}, true)
	return context.WithValue(ctx, hqKey{}, HQApproval{ID: approvalID, Approver: approverRef}), nil
}

// HQAuthorized reports whether Centralized Admin (HQ) authorized this request:
// it came from the admin bridge, with or without an HQ approval. HQ, not
// pricing_operators, then decides who may act.
func HQAuthorized(ctx context.Context) bool {
	value, _ := ctx.Value(hqAuthorityKey{}).(bool)
	return value
}

// HQApprovalFrom returns the HQ approval carried by ctx, if any.
func HQApprovalFrom(ctx context.Context) (HQApproval, bool) {
	value, ok := ctx.Value(hqKey{}).(HQApproval)
	return value, ok
}
