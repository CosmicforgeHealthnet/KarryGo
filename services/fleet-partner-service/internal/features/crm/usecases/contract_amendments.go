package usecases

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/repositories"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// CreateContractAmendmentInput proposes a new version of an active contract.
// Content sections left empty are carried over from the version in force.
type CreateContractAmendmentInput struct {
	EffectiveFrom      time.Time
	EffectiveTo        *time.Time
	ServiceScope       models.JSONMap
	CommercialSnapshot models.JSONMap
	RenewalTerms       models.JSONMap
	TerminationTerms   models.JSONMap
	Reason             string
	ExpectedVersion    int64
	IdempotencyKey     string
	CorrelationID      string
	CausationID        string
}

// amendmentApprovalPayload is exactly what an approver signs off: the
// contract, the version the amendment was drafted against and the content.
func amendmentApprovalPayload(contract models.Contract, a models.ContractAmendment) map[string]any {
	return map[string]any{
		"contractId":            contract.ID,
		"contractNumber":        contract.ContractNumber,
		"customerId":            contract.CustomerID,
		"amendmentId":           a.ID,
		"baseVersionId":         a.BaseVersionID,
		"proposedVersionNumber": a.ProposedVersionNumber,
		"effectiveFrom":         a.EffectiveFrom.UTC().Format(time.RFC3339),
		"contentFingerprint":    a.ContentFingerprint,
	}
}

// amendmentFingerprint hashes everything that defines the amended agreement.
func amendmentFingerprint(contract models.Contract, a models.ContractAmendment) string {
	proposed := contract
	proposed.EffectiveFrom, proposed.EffectiveTo = a.EffectiveFrom, a.EffectiveTo
	proposed.ServiceScope, proposed.CommercialSnapshot = a.ServiceScope, a.CommercialSnapshot
	proposed.RenewalTerms, proposed.TerminationTerms = a.RenewalTerms, a.TerminationTerms
	return fingerprint(contractFingerprint(proposed), a.BaseVersionID, a.Reason)
}

// CreateContractAmendment records an amendment of an ACTIVE contract (W4,
// Section 59 POST /contracts/{id}/amendments).
//
// The amendment is a proposal for the next immutable contract version with
// its own effective dates; the version in force and every earlier version are
// never edited. It goes through the same approval policy as a contract
// activation (CRM_CONTRACT_ACTIVATION), so a change to an agreement needs the
// same sign-off as the agreement did. A newer amendment replaces an open one
// (which becomes SUPERSEDED), so a rejected proposal never blocks the next.
// The idempotency key is stored on the amendment, so a retry returns it.
func (s *Service) CreateContractAmendment(ctx context.Context, t tenant.Context, contractID string,
	input CreateContractAmendmentInput) (models.ContractAmendment, error) {
	var zero models.ContractAmendment
	if err := s.writeEnabled(s.opts.Flags.ContractsEnabled); err != nil {
		return zero, err
	}
	if err := requireExpectedVersion(input.ExpectedVersion); err != nil {
		return zero, err
	}
	if err := requireIdempotencyKey(input.IdempotencyKey); err != nil {
		return zero, err
	}
	input.Reason = strings.TrimSpace(input.Reason)
	if input.Reason == "" {
		return zero, badRequest(errorcodes.ContractInvalidState, "An amendment needs a reason.")
	}
	if input.EffectiveFrom.IsZero() {
		return zero, badRequest(errorcodes.ContractInvalidState, "effectiveFrom is required.")
	}
	if input.EffectiveTo != nil && !input.EffectiveTo.After(input.EffectiveFrom) {
		return zero, badRequest(errorcodes.ContractInvalidState, "effectiveTo must be after effectiveFrom.")
	}
	if existing, err := s.opts.Repository.FindContractAmendmentByKey(ctx, nil, t.OrganizationID,
		input.IdempotencyKey); err == nil {
		if existing.ContractID != contractID {
			return zero, conflict(errorcodes.ContractVersionConflict,
				"This idempotency key was already used for another contract.")
		}
		return existing, nil
	} else if !errors.Is(err, repositories.ErrNotFound) {
		return zero, err
	}

	var amendment models.ContractAmendment
	err := s.withTx(ctx, func(tx pgx.Tx) error {
		contract, txErr := s.opts.Repository.LockContract(ctx, tx, t.OrganizationID, contractID)
		if txErr != nil {
			return translate(txErr, "Contract", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
		}
		if !t.BranchPermitted(contract.BranchID) {
			return notFound("Contract")
		}
		if contract.Status != models.ContractActive {
			return conflict(errorcodes.ContractNotActive, "Only an active contract can be amended.")
		}
		if contract.Version != input.ExpectedVersion {
			return conflict(errorcodes.ContractVersionConflict,
				"This record changed elsewhere. Reload the saved record before retrying.")
		}
		base, txErr := s.opts.Repository.GetContractVersion(ctx, tx, t.OrganizationID, contractID,
			contract.ActiveVersionID)
		if txErr != nil {
			return translate(txErr, "Contract version", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
		}
		if input.EffectiveFrom.Before(base.EffectiveFrom) {
			return badRequest(errorcodes.ContractInvalidState,
				"An amendment cannot take effect before the version it amends.")
		}
		customer, txErr := s.requireCustomer(ctx, tx, t, contract.CustomerID)
		if txErr != nil {
			return txErr
		}
		if txErr = requireCommittableCustomer(customer); txErr != nil {
			return txErr
		}
		if txErr = s.requireNoBlockingCreditHold(ctx, tx, t.OrganizationID, contract.CustomerID); txErr != nil {
			return txErr
		}
		next, txErr := s.opts.Repository.NextContractVersionNumber(ctx, tx, t.OrganizationID, contractID)
		if txErr != nil {
			return txErr
		}

		effectiveTo := input.EffectiveTo
		if effectiveTo == nil && contract.EffectiveTo != nil && contract.EffectiveTo.After(input.EffectiveFrom) {
			effectiveTo = contract.EffectiveTo
		}
		pick := func(proposed, current models.JSONMap) models.JSONMap {
			if len(proposed) > 0 {
				return proposed
			}
			return current
		}
		amendment = models.ContractAmendment{
			ID: ids.New(repositories.PrefixContractAmendment), OrganizationID: t.OrganizationID,
			ContractID: contractID, BaseVersionID: base.ID, ProposedVersionNumber: next,
			EffectiveFrom: input.EffectiveFrom, EffectiveTo: effectiveTo,
			ServiceScope:       pick(input.ServiceScope, contract.ServiceScope),
			CommercialSnapshot: pick(input.CommercialSnapshot, contract.CommercialSnapshot),
			RenewalTerms:       pick(input.RenewalTerms, contract.RenewalTerms),
			TerminationTerms:   pick(input.TerminationTerms, contract.TerminationTerms),
			Reason:             input.Reason, Status: models.AmendmentApproved,
			IdempotencyKey: input.IdempotencyKey, CreatedBy: t.OrganizationUserID,
		}
		if len(amendment.CommercialSnapshot) == 0 || len(amendment.TerminationTerms) == 0 {
			return badRequest(errorcodes.ContractInvalidState,
				"An amendment needs a commercial snapshot and termination terms.")
		}
		amendment.ContentFingerprint = amendmentFingerprint(contract, amendment)

		// A newer proposal replaces an open one.
		if open, openErr := s.opts.Repository.OpenContractAmendment(ctx, tx, t.OrganizationID, contractID); openErr == nil {
			if _, txErr = s.opts.Repository.CloseContractAmendment(ctx, tx, t.OrganizationID, open.ID,
				models.AmendmentSuperseded, "", t.OrganizationUserID); txErr != nil {
				return txErr
			}
			if txErr = s.record(ctx, tx, t, "crm.contract.amendment_superseded", "contract_amendment",
				open.ID, map[string]any{"status": open.Status},
				map[string]any{"status": models.AmendmentSuperseded, "supersededBy": amendment.ID}, ""); txErr != nil {
				return txErr
			}
		} else if !errors.Is(openErr, repositories.ErrNotFound) {
			return openErr
		}

		if s.opts.Approvals != nil {
			approvalID, approvalErr := s.opts.Approvals.Request(ctx, ApprovalRequestInput{
				OrganizationID: t.OrganizationID, OrganizationUserID: t.OrganizationUserID,
				BranchID: contract.BranchID, ResourceType: "contract_amendment", ResourceID: amendment.ID,
				Action: "activate", OperationType: "CRM_CONTRACT_ACTIVATION",
				Payload:                amendmentApprovalPayload(contract, amendment),
				ExpectedSubjectVersion: contract.Version, IdempotencyKey: input.IdempotencyKey,
				CorrelationID: input.CorrelationID, CausationID: input.CausationID,
			})
			if approvalErr != nil {
				return approvalErr
			}
			if approvalID != "" {
				amendment.ApprovalRequestID, amendment.Status = approvalID, models.AmendmentAwaitingApproval
			}
		}
		created, txErr := s.opts.Repository.CreateContractAmendment(ctx, tx, amendment)
		if txErr != nil {
			if errors.Is(txErr, repositories.ErrDuplicate) {
				return conflict(errorcodes.ContractVersionConflict,
					"Another amendment was recorded for this contract at the same time.")
			}
			return txErr
		}
		amendment = created
		if txErr = s.opts.Repository.AppendContractHistory(ctx, tx, models.ContractHistory{
			OrganizationID: t.OrganizationID, ContractID: contractID,
			PreviousStatus: contract.Status, NewStatus: contract.Status,
			ReasonCode: "amendment_created:" + amendment.ID, ActorType: string(t.ActorType),
			ActorID: t.ActorID, CorrelationID: input.CorrelationID,
		}); txErr != nil {
			return txErr
		}
		if txErr = s.record(ctx, tx, t, "crm.contract.amendment_created", "contract", contractID, nil,
			map[string]any{"amendmentId": amendment.ID, "status": amendment.Status,
				"proposedVersionNumber": amendment.ProposedVersionNumber,
				"effectiveFrom":         amendment.EffectiveFrom.UTC().Format(time.RFC3339Nano),
				"approvalRequestId":     amendment.ApprovalRequestID}, input.Reason); txErr != nil {
			return txErr
		}
		return s.publish(ctx, tx, EventContractAmendmentCreated, "contract", contractID, contract.Version,
			t.OrganizationID, input.CorrelationID, map[string]any{
				"contractId": contractID, "organizationId": t.OrganizationID,
				"customerId": contract.CustomerID, "amendmentId": amendment.ID,
				"baseVersionId": amendment.BaseVersionID, "proposedVersionNumber": amendment.ProposedVersionNumber,
				"effectiveFrom": amendment.EffectiveFrom.UTC().Format(time.RFC3339Nano),
				"status":        amendment.Status, "occurredAt": amendment.CreatedAt.UTC().Format(time.RFC3339Nano),
			})
	})
	if err != nil {
		return zero, err
	}
	return amendment, nil
}

// ActivateContractAmendmentInput brings an approved amendment into force.
type ActivateContractAmendmentInput struct {
	SignatoryReferences []string
	ExpectedVersion     int64
	IdempotencyKey      string
	CorrelationID       string
}

// ActivateContractAmendment freezes an approved amendment into the contract's
// next immutable version and makes it the version in force.
//
// Activation follows the contract activation rules: the approval (when the
// policy required one) must still match the exact content, the customer must
// still be active, unrestricted and free of a blocking credit hold, and the
// mandatory documents must be ready. The amendment must have been drafted
// against the version currently in force; an amendment overtaken by another
// is refused rather than applied on top of content its approver never saw.
func (s *Service) ActivateContractAmendment(ctx context.Context, t tenant.Context, contractID, amendmentID string,
	input ActivateContractAmendmentInput) (models.Contract, models.ContractVersion, error) {
	if err := s.writeEnabled(s.opts.Flags.ContractActivation); err != nil {
		return models.Contract{}, models.ContractVersion{}, err
	}
	if err := requireExpectedVersion(input.ExpectedVersion); err != nil {
		return models.Contract{}, models.ContractVersion{}, err
	}
	if err := requireIdempotencyKey(input.IdempotencyKey); err != nil {
		return models.Contract{}, models.ContractVersion{}, err
	}
	var contract models.Contract
	var version models.ContractVersion
	err := s.withTx(ctx, func(tx pgx.Tx) error {
		current, txErr := s.opts.Repository.LockContract(ctx, tx, t.OrganizationID, contractID)
		if txErr != nil {
			return translate(txErr, "Contract", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
		}
		if !t.BranchPermitted(current.BranchID) {
			return notFound("Contract")
		}
		amendment, txErr := s.opts.Repository.LockContractAmendment(ctx, tx, t.OrganizationID, contractID, amendmentID)
		if txErr != nil {
			return translate(txErr, "Contract amendment", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
		}
		// Replay of a completed activation returns the version it produced.
		if amendment.Status == models.AmendmentActivated && current.ActiveVersionID == amendment.ContractVersionID {
			contract = current
			version, txErr = s.opts.Repository.GetContractVersion(ctx, tx, t.OrganizationID, contractID, amendment.ContractVersionID)
			return translate(txErr, "Contract version", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
		}
		if !models.OpenAmendment(amendment.Status) {
			return conflict(errorcodes.ContractInvalidState, "This amendment can no longer be activated.")
		}
		if current.Status != models.ContractActive {
			return conflict(errorcodes.ContractNotActive, "Only an active contract can take an amendment.")
		}
		if current.Version != input.ExpectedVersion {
			return conflict(errorcodes.ContractVersionConflict,
				"This record changed elsewhere. Reload the saved record before retrying.")
		}
		if amendment.BaseVersionID != current.ActiveVersionID {
			return conflict(errorcodes.ContractVersionConflict,
				"The contract version this amendment was drafted against is no longer in force.")
		}
		if amendment.ApprovalRequestID != "" && s.opts.Approvals != nil {
			if txErr = s.opts.Approvals.RequireApproved(ctx, t.OrganizationID, amendment.ApprovalRequestID,
				amendmentApprovalPayload(current, amendment)); txErr != nil {
				return txErr
			}
		}
		customer, txErr := s.requireCustomer(ctx, tx, t, current.CustomerID)
		if txErr != nil {
			return txErr
		}
		if customer.Status != models.CustomerStatusActive {
			return conflict(errorcodes.ContractActivationBlocked,
				"The customer must be active before an amendment can be activated.")
		}
		if customer.RiskStatus == models.RiskRestricted {
			return conflict(errorcodes.CustomerRiskRestricted,
				"A restricted customer cannot have a contract amendment activated.")
		}
		if txErr = s.requireNoBlockingCreditHold(ctx, tx, t.OrganizationID, current.CustomerID); txErr != nil {
			return txErr
		}
		if txErr = s.opts.Repository.RequireMandatoryContractDocumentsReady(ctx, tx, t.OrganizationID, contractID); txErr != nil {
			if errors.Is(txErr, repositories.ErrDocumentNotReady) {
				return conflict(errorcodes.ContractDocumentNotReady,
					"A required contract document is not confirmed safe and ready.")
			}
			return txErr
		}
		documents, txErr := s.opts.Repository.ListContractDocuments(ctx, tx, t.OrganizationID, contractID)
		if txErr != nil {
			return txErr
		}
		documentIDs := make([]string, 0, len(documents))
		for _, document := range documents {
			documentIDs = append(documentIDs, document.ID)
		}
		version, txErr = s.opts.Repository.CreateContractVersion(ctx, tx, models.ContractVersion{
			ID: ids.New(repositories.PrefixContractVersion), OrganizationID: t.OrganizationID,
			ContractID: contractID, VersionNumber: amendment.ProposedVersionNumber,
			CustomerSnapshot:     customerSnapshot(customer),
			ServiceScopeSnapshot: amendment.ServiceScope, CommercialSnapshot: amendment.CommercialSnapshot,
			EffectiveFrom: amendment.EffectiveFrom, EffectiveTo: amendment.EffectiveTo,
			RenewalTerms: amendment.RenewalTerms, TerminationTerms: amendment.TerminationTerms,
			DocumentReferences: documentIDs, ApprovalRequestID: amendment.ApprovalRequestID,
			SignatoryReferences: input.SignatoryReferences, ContentFingerprint: amendment.ContentFingerprint,
			ActivatedBy: t.OrganizationUserID,
		})
		if txErr != nil {
			return translate(txErr, "Contract version", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
		}
		if contract, txErr = s.opts.Repository.ApplyContractAmendment(ctx, tx, t.OrganizationID, contractID,
			input.ExpectedVersion, amendment, version.ID, t.OrganizationUserID); txErr != nil {
			return translate(txErr, "Contract", errorcodes.ContractNotFound, errorcodes.ContractVersionConflict)
		}
		if _, txErr = s.opts.Repository.CloseContractAmendment(ctx, tx, t.OrganizationID, amendment.ID,
			models.AmendmentActivated, version.ID, t.OrganizationUserID); txErr != nil {
			return txErr
		}
		if txErr = s.opts.Repository.AppendContractHistory(ctx, tx, models.ContractHistory{
			OrganizationID: t.OrganizationID, ContractID: contractID,
			PreviousStatus: current.Status, NewStatus: contract.Status,
			ReasonCode: "amendment_activated:" + amendment.ID, ActorType: string(t.ActorType),
			ActorID: t.ActorID, CorrelationID: input.CorrelationID,
		}); txErr != nil {
			return txErr
		}
		if txErr = s.record(ctx, tx, t, "crm.contract.amendment_activated", "contract", contractID,
			map[string]any{"activeVersionId": current.ActiveVersionID, "currentVersion": current.CurrentVersion},
			map[string]any{"activeVersionId": version.ID, "currentVersion": contract.CurrentVersion,
				"amendmentId": amendment.ID}, ""); txErr != nil {
			return txErr
		}
		payload := contractStatusEventPayload(contract, current.Status, "amendment_activated")
		payload["amendmentId"] = amendment.ID
		payload["activeVersionId"] = version.ID
		return s.publish(ctx, tx, EventContractActivated, "contract", contractID, contract.Version,
			t.OrganizationID, input.CorrelationID, payload)
	})
	if err != nil {
		return models.Contract{}, models.ContractVersion{}, err
	}
	return contract, version, nil
}
