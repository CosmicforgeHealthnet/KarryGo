package repositories

import (
	"context"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
)

// Section 58.7 (X1) asset verification persistence. Every write carries the
// from-status and the expected version, so a verification command can never
// skip the state machine (the status guard trigger re-checks it).

// SubmitAssetVerification moves a DRAFT asset to PENDING_VERIFICATION.
func (r *Repository) SubmitAssetVerification(ctx context.Context, q database.Querier, org, id string, expected int64, actor string) (models.Asset, error) {
	return scanAsset(r.q(q).QueryRow(ctx, `UPDATE fleet_partner_assets SET operational_status='PENDING_VERIFICATION',
		verification_submitted_by=$4, verification_submitted_at=now(), verification_rejection_reason=NULL,
		version=version+1, updated_at=now()
		WHERE organization_id=$1 AND id=$2 AND version=$3 AND operational_status='DRAFT' AND lifecycle_status='ACTIVE'
		RETURNING `+assetCols, org, id, expected, actor))
}

// VerifyAsset moves a PENDING_VERIFICATION asset to AVAILABLE.
func (r *Repository) VerifyAsset(ctx context.Context, q database.Querier, org, id string, expected int64, actor string) (models.Asset, error) {
	return scanAsset(r.q(q).QueryRow(ctx, `UPDATE fleet_partner_assets SET operational_status='AVAILABLE',
		verified_by=$4, verified_at=now(), version=version+1, updated_at=now()
		WHERE organization_id=$1 AND id=$2 AND version=$3 AND operational_status='PENDING_VERIFICATION' AND lifecycle_status='ACTIVE'
		RETURNING `+assetCols, org, id, expected, actor))
}

// RejectAssetVerification returns a PENDING_VERIFICATION asset to DRAFT for
// remediation, recording why.
func (r *Repository) RejectAssetVerification(ctx context.Context, q database.Querier, org, id string, expected int64, reason string) (models.Asset, error) {
	return scanAsset(r.q(q).QueryRow(ctx, `UPDATE fleet_partner_assets SET operational_status='DRAFT',
		verification_rejection_reason=$4, version=version+1, updated_at=now()
		WHERE organization_id=$1 AND id=$2 AND version=$3 AND operational_status='PENDING_VERIFICATION' AND lifecycle_status='ACTIVE'
		RETURNING `+assetCols, org, id, expected, reason))
}

// UsableAssetDocumentCount counts the asset's documents that are neither
// rejected, revoked nor expired: the "required documents submitted"
// precondition of DRAFT -> PENDING_VERIFICATION.
func (r *Repository) UsableAssetDocumentCount(ctx context.Context, q database.Querier, org, assetID string) (int, error) {
	var n int
	e := r.q(q).QueryRow(ctx, `SELECT count(*) FROM fleet_partner_asset_documents WHERE organization_id=$1 AND asset_id=$2
		AND verification_status NOT IN('EXPIRED','REVOKED','REJECTED') AND (expires_at IS NULL OR expires_at>now())`, org, assetID).Scan(&n)
	return n, e
}
