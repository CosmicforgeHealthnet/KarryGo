package repositories

import (
	"context"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
)

const amendmentColumns = `id, organization_id, contract_id, base_version_id, proposed_version_number,
	effective_from, effective_to, service_scope, commercial_snapshot, renewal_terms, termination_terms,
	reason, content_fingerprint, status, COALESCE(approval_request_id, ''), COALESCE(contract_version_id, ''),
	idempotency_key, created_by, activated_by, activated_at, version, created_at, updated_at`

func scanAmendment(row pgx.Row) (models.ContractAmendment, error) {
	var a models.ContractAmendment
	var scope, commercial, renewal, termination []byte
	err := row.Scan(&a.ID, &a.OrganizationID, &a.ContractID, &a.BaseVersionID, &a.ProposedVersionNumber,
		&a.EffectiveFrom, &a.EffectiveTo, &scope, &commercial, &renewal, &termination,
		&a.Reason, &a.ContentFingerprint, &a.Status, &a.ApprovalRequestID, &a.ContractVersionID,
		&a.IdempotencyKey, &a.CreatedBy, &a.ActivatedBy, &a.ActivatedAt, &a.Version, &a.CreatedAt, &a.UpdatedAt)
	if err != nil {
		return a, scanErr(err)
	}
	a.ServiceScope = decodeJSONMap(scope)
	a.CommercialSnapshot = decodeJSONMap(commercial)
	a.RenewalTerms = decodeJSONMap(renewal)
	a.TerminationTerms = decodeJSONMap(termination)
	return a, nil
}

// CreateContractAmendment inserts a proposed amendment. A second open
// amendment for the contract, or a reused idempotency key, is ErrDuplicate.
func (r *Repository) CreateContractAmendment(ctx context.Context, q database.Querier,
	a models.ContractAmendment) (models.ContractAmendment, error) {
	scope, err := encodeJSON(a.ServiceScope)
	if err != nil {
		return a, err
	}
	commercial, err := encodeJSON(a.CommercialSnapshot)
	if err != nil {
		return a, err
	}
	renewal, err := encodeJSON(a.RenewalTerms)
	if err != nil {
		return a, err
	}
	termination, err := encodeJSON(a.TerminationTerms)
	if err != nil {
		return a, err
	}
	created, err := scanAmendment(r.q(q).QueryRow(ctx, `
		INSERT INTO fleet_partner_contract_amendments
			(id, organization_id, contract_id, base_version_id, proposed_version_number, effective_from,
			 effective_to, service_scope, commercial_snapshot, renewal_terms, termination_terms, reason,
			 content_fingerprint, status, approval_request_id, idempotency_key, created_by)
		VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,NULLIF($15,''),$16,$17)
		RETURNING `+amendmentColumns,
		a.ID, a.OrganizationID, a.ContractID, a.BaseVersionID, a.ProposedVersionNumber, a.EffectiveFrom,
		a.EffectiveTo, scope, commercial, renewal, termination, a.Reason, a.ContentFingerprint, a.Status,
		a.ApprovalRequestID, a.IdempotencyKey, a.CreatedBy))
	if err != nil {
		return created, classify(err, "create contract amendment")
	}
	return created, nil
}

// FindContractAmendmentByKey returns the amendment created with an
// idempotency key.
func (r *Repository) FindContractAmendmentByKey(ctx context.Context, q database.Querier,
	organizationID, key string) (models.ContractAmendment, error) {
	return scanAmendment(r.q(q).QueryRow(ctx, `SELECT `+amendmentColumns+`
		FROM fleet_partner_contract_amendments WHERE organization_id = $1 AND idempotency_key = $2`,
		organizationID, key))
}

// LockContractAmendment reads one amendment of a contract FOR UPDATE.
func (r *Repository) LockContractAmendment(ctx context.Context, q database.Querier,
	organizationID, contractID, amendmentID string) (models.ContractAmendment, error) {
	return scanAmendment(r.q(q).QueryRow(ctx, `SELECT `+amendmentColumns+`
		FROM fleet_partner_contract_amendments
		WHERE organization_id = $1 AND contract_id = $2 AND id = $3 FOR UPDATE`,
		organizationID, contractID, amendmentID))
}

// OpenContractAmendment returns the contract's open amendment, if any.
func (r *Repository) OpenContractAmendment(ctx context.Context, q database.Querier,
	organizationID, contractID string) (models.ContractAmendment, error) {
	return scanAmendment(r.q(q).QueryRow(ctx, `SELECT `+amendmentColumns+`
		FROM fleet_partner_contract_amendments
		WHERE organization_id = $1 AND contract_id = $2 AND status IN ('AWAITING_APPROVAL', 'APPROVED')
		FOR UPDATE`, organizationID, contractID))
}

// CloseContractAmendment moves an open amendment to ACTIVATED (recording the
// version it became) or SUPERSEDED.
func (r *Repository) CloseContractAmendment(ctx context.Context, q database.Querier,
	organizationID, amendmentID, status, contractVersionID, actor string) (models.ContractAmendment, error) {
	updated, err := scanAmendment(r.q(q).QueryRow(ctx, `
		UPDATE fleet_partner_contract_amendments SET
			status = $3,
			contract_version_id = NULLIF($4, ''),
			activated_by = CASE WHEN $3 = 'ACTIVATED' THEN $5 ELSE activated_by END,
			activated_at = CASE WHEN $3 = 'ACTIVATED' THEN now() ELSE activated_at END,
			version = version + 1, updated_at = now()
		WHERE organization_id = $1 AND id = $2 AND status IN ('AWAITING_APPROVAL', 'APPROVED')
		RETURNING `+amendmentColumns, organizationID, amendmentID, status, contractVersionID, actor))
	if err != nil {
		return updated, classify(err, "close contract amendment")
	}
	return updated, nil
}

// NextContractVersionNumber is one more than the highest activated version.
func (r *Repository) NextContractVersionNumber(ctx context.Context, q database.Querier,
	organizationID, contractID string) (int, error) {
	var next int
	err := r.q(q).QueryRow(ctx, `SELECT COALESCE(max(version_number), 0) + 1
		FROM fleet_partner_contract_versions WHERE organization_id = $1 AND contract_id = $2`,
		organizationID, contractID).Scan(&next)
	return next, classify(err, "next contract version number")
}

// ApplyContractAmendment brings an activated amendment into force on the
// contract row: its agreement content, the new active version and version
// number. The contract must still be ACTIVE at the expected version.
func (r *Repository) ApplyContractAmendment(ctx context.Context, q database.Querier,
	organizationID, contractID string, expectedVersion int64, a models.ContractAmendment,
	activeVersionID, actor string) (models.Contract, error) {
	scope, err := encodeJSON(a.ServiceScope)
	if err != nil {
		return models.Contract{}, err
	}
	commercial, err := encodeJSON(a.CommercialSnapshot)
	if err != nil {
		return models.Contract{}, err
	}
	renewal, err := encodeJSON(a.RenewalTerms)
	if err != nil {
		return models.Contract{}, err
	}
	termination, err := encodeJSON(a.TerminationTerms)
	if err != nil {
		return models.Contract{}, err
	}
	updated, err := scanContract(r.q(q).QueryRow(ctx, `
		UPDATE fleet_partner_contracts SET
			effective_from = $4, effective_to = $5, service_scope = $6, commercial_snapshot = $7,
			renewal_terms = $8, termination_terms = $9, current_version = $10,
			active_version_id = $11, updated_by = $12, version = version + 1, updated_at = now()
		WHERE organization_id = $1 AND id = $2 AND version = $3 AND status = 'ACTIVE'
		RETURNING `+contractColumns,
		organizationID, contractID, expectedVersion, a.EffectiveFrom, a.EffectiveTo, scope, commercial,
		renewal, termination, a.ProposedVersionNumber, activeVersionID, actor))
	if err != nil {
		return updated, r.classifyContractWrite(ctx, q, organizationID, contractID, err,
			"apply contract amendment")
	}
	return updated, nil
}
