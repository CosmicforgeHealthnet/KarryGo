package usecases

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// Contract approval resolution (Section 58 / contract lifecycle). A contract
// submitted while an approval policy applies waits in AWAITING_APPROVAL; the
// approval decision moves it to APPROVED, or back to DRAFT when the request
// is rejected, expired or invalidated. Before this existed nothing performed
// that move, so such a contract could never be activated.

// contractApprovalPayload is the controlled action submission raised and
// activation presents; both must hash identically.
func contractApprovalPayload(contract models.Contract) map[string]any {
	return map[string]any{
		"contractId":         contract.ID,
		"contractNumber":     contract.ContractNumber,
		"customerId":         contract.CustomerID,
		"effectiveFrom":      contract.EffectiveFrom.UTC().Format(time.RFC3339),
		"contentFingerprint": contractFingerprint(contract),
	}
}

// Contract approval outcomes.
const (
	contractApprovalApproved = "APPROVED"
	contractApprovalDenied   = "DENIED"
	contractApprovalPending  = "PENDING"
)

// classifyContractApproval maps the approval framework's answer onto an
// outcome. A rejected, expired, invalidated or mismatched request can never
// authorize this contract, so it is DENIED; a request still collecting
// decisions is PENDING; any other error is returned.
func classifyContractApproval(err error) (string, error) {
	if err == nil {
		return contractApprovalApproved, nil
	}
	switch apperrors.From(err).Code {
	case errorcodes.ApprovalQuorumNotMet:
		return contractApprovalPending, nil
	case errorcodes.ApprovalAlreadyResolved, errorcodes.ApprovalExpired, errorcodes.ApprovalInvalidated,
		errorcodes.ApprovalFingerprintMismatch, errorcodes.ApprovalNotExecutable:
		return contractApprovalDenied, nil
	}
	return "", err
}

// resolveContractApprovalTx applies the approval decision to an
// AWAITING_APPROVAL contract inside the caller's transaction, with history,
// audit and outbox event. It returns the (possibly unchanged) contract.
func (s *Service) resolveContractApprovalTx(ctx context.Context, tx pgx.Tx, t tenant.Context,
	contract models.Contract, correlationID string) (models.Contract, error) {
	if contract.Status != models.ContractAwaitingApproval || contract.ApprovalRequestID == "" || s.opts.Approvals == nil {
		return contract, nil
	}
	outcome, err := classifyContractApproval(s.opts.Approvals.RequireApproved(ctx, t.OrganizationID,
		contract.ApprovalRequestID, contractApprovalPayload(contract)))
	if err != nil || outcome == contractApprovalPending {
		return contract, err
	}
	target, event, reason := models.ContractApproved, EventContractApproved, "approval_approved"
	if outcome == contractApprovalDenied {
		target, event, reason = models.ContractDraft, EventContractApprovalDenied, "approval_denied"
	}
	actor := t.OrganizationUserID
	if actor == "" {
		actor = models.ActorSystem
	}
	updated, err := s.opts.Repository.TransitionContract(ctx, tx, t.OrganizationID, contract.ID,
		contract.Version, repositories.ContractTransition{
			FromStatus: models.ContractAwaitingApproval, ToStatus: target, Actor: actor,
		})
	if err != nil {
		return contract, translate(err, "Contract", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
	}
	if err := s.opts.Repository.AppendContractHistory(ctx, tx, models.ContractHistory{
		OrganizationID: t.OrganizationID, ContractID: contract.ID,
		PreviousStatus: contract.Status, NewStatus: updated.Status, ReasonCode: reason,
		ActorType: string(t.ActorType), ActorID: t.ActorID, CorrelationID: correlationID,
	}); err != nil {
		return contract, err
	}
	entry := auditEntry{
		OrganizationID: t.OrganizationID, ActorType: string(t.ActorType), ActorID: t.ActorID,
		Action: "crm.contract.approval_resolved", ResourceType: "contract", ResourceID: contract.ID,
		PreviousValues: map[string]any{"status": contract.Status},
		NewValues:      map[string]any{"status": updated.Status},
		Reason:         reason, ApprovalReference: contract.ApprovalRequestID, CorrelationID: correlationID,
	}
	if err := s.audit.Record(ctx, tx, entry); err != nil {
		return contract, err
	}
	if err := s.publish(ctx, tx, event, "contract", contract.ID, updated.Version, t.OrganizationID,
		correlationID, contractStatusEventPayload(updated, contract.Status, reason)); err != nil {
		return contract, err
	}
	return updated, nil
}

// ResolveContractApprovals is the worker pass that applies approval
// decisions to contracts waiting on them.
func (s *Service) ResolveContractApprovals(ctx context.Context, config WorkerConfig) (int, error) {
	config = config.normalized()
	candidates, err := s.opts.Repository.ClaimAwaitingApprovalContracts(ctx, config.BatchSize)
	if err != nil {
		return 0, err
	}
	resolved := 0
	for _, candidate := range candidates {
		organizationID, contractID := candidate.OrganizationID, candidate.ID
		system := tenant.Context{OrganizationID: organizationID, ActorType: tenant.ActorTypeSystem, ActorID: config.Owner}
		txErr := s.withTx(ctx, func(tx pgx.Tx) error {
			contract, lockErr := s.opts.Repository.LockContract(ctx, tx, organizationID, contractID)
			if lockErr != nil {
				return lockErr
			}
			updated, resolveErr := s.resolveContractApprovalTx(ctx, tx, system, contract, "")
			if resolveErr == nil && updated.Status != contract.Status {
				resolved++
			}
			return resolveErr
		})
		if txErr != nil {
			s.count("crm_worker_errors_total", map[string]string{"worker": "contract_approval"})
		}
	}
	return resolved, nil
}
