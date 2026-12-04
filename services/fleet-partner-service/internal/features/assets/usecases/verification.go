package usecases

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/assets/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// Section 58.7 (X1): asset DRAFT -> PENDING_VERIFICATION -> AVAILABLE, with
// rejection back to DRAFT for remediation (ADR-017). POST /assets keeps its
// released behaviour (the asset is created AVAILABLE) unless the request
// asks for a draft.

func (s *Service) verification() (VerificationRepository, error) {
	if r, ok := s.repo.(VerificationRepository); ok {
		return r, nil
	}
	return nil, apperrors.Unavailable("Asset verification is unavailable.", nil)
}

// CreateDraftAsset registers an asset in DRAFT. It is not in operation and
// cannot be reserved, assigned or used until it is verified.
func (s *Service) CreateDraftAsset(ctx context.Context, t tenant.Context, v models.Asset) (models.Asset, error) {
	return s.createAsset(ctx, t, v, true)
}

// SubmitAssetVerification moves a DRAFT asset to PENDING_VERIFICATION once
// its identity (registration reference), ownership and at least one usable
// document are recorded.
func (s *Service) SubmitAssetVerification(ctx context.Context, t tenant.Context, id string, in models.VerificationInput) (models.Asset, error) {
	repo, e := s.verification()
	if e != nil {
		return models.Asset{}, e
	}
	if e := s.gate(s.o.Flags.Assets, true); e != nil {
		return models.Asset{}, e
	}
	old, e := s.GetAsset(ctx, t, id)
	if e != nil {
		return old, e
	}
	if in.ExpectedVersion <= 0 {
		return old, apperrors.BadRequest("expectedVersion is required.", nil)
	}
	if old.OperationalStatus != models.OpDraft || old.LifecycleStatus != models.LifecycleActive {
		return old, apperrors.Conflict("Only a draft asset can be submitted for verification.", nil)
	}
	var missing []apperrors.FieldViolation
	if strings.TrimSpace(old.RegistrationReference) == "" {
		missing = append(missing, apperrors.FieldViolation{Field: "registrationReference", Message: "Identity is required before verification."})
	}
	if strings.TrimSpace(old.OwnershipType) == "" {
		missing = append(missing, apperrors.FieldViolation{Field: "ownershipType", Message: "Ownership is required before verification."})
	}
	if len(missing) > 0 {
		return old, apperrors.Validation("The asset is missing details required for verification.", missing)
	}
	var out models.Asset
	e = s.tx(ctx, func(tx pgx.Tx) error {
		docs, x := repo.UsableAssetDocumentCount(ctx, tx, t.OrganizationID, id)
		if x != nil {
			return x
		}
		if docs == 0 {
			return apperrors.Validation("At least one current asset document is required before verification.",
				[]apperrors.FieldViolation{{Field: "documents", Message: "Add the asset's required documents first."}})
		}
		out, x = repo.SubmitAssetVerification(ctx, tx, t.OrganizationID, id, in.ExpectedVersion, t.ActorID)
		if errors.Is(x, pgx.ErrNoRows) {
			return apperrors.Conflict("Version conflict.", nil)
		}
		if x != nil {
			return x
		}
		if x = s.assetHistory(ctx, tx, t, id, old.OperationalStatus, out.OperationalStatus, out.LifecycleStatus, "VERIFICATION_SUBMITTED", out.Version, out); x != nil {
			return x
		}
		return s.record(ctx, tx, t, "asset.pending_verification.v1", "asset", id, out.Version,
			map[string]any{"assetId": id, "operationalStatus": out.OperationalStatus, "state": out.State})
	})
	return out, e
}

// VerifyAsset completes verification: PENDING_VERIFICATION -> AVAILABLE.
// The person who submitted the asset cannot verify it, every document must
// still be current and no safety block may be in force.
func (s *Service) VerifyAsset(ctx context.Context, t tenant.Context, id string, in models.VerificationInput) (models.Asset, error) {
	repo, e := s.verification()
	if e != nil {
		return models.Asset{}, e
	}
	if e := s.gate(s.o.Flags.Assets, true); e != nil {
		return models.Asset{}, e
	}
	old, e := s.GetAsset(ctx, t, id)
	if e != nil {
		return old, e
	}
	if in.ExpectedVersion <= 0 {
		return old, apperrors.BadRequest("expectedVersion is required.", nil)
	}
	if old.OperationalStatus != models.OpPendingVerification {
		return old, apperrors.Conflict("Only an asset pending verification can be verified.", nil)
	}
	if old.VerificationSubmittedBy != nil && *old.VerificationSubmittedBy == t.ActorID {
		return old, errorcodes.Forbidden(errorcodes.ApprovalSelfDecisionForbidden, "You cannot verify an asset you submitted for verification.")
	}
	var out models.Asset
	e = s.tx(ctx, func(tx pgx.Tx) error {
		if _, x := s.repo.LockAsset(ctx, tx, t.OrganizationID, id); x != nil {
			return x
		}
		if s.repo.DocumentExpired(ctx, t.OrganizationID, id) {
			return apperrors.Conflict("An asset document is expired, revoked or rejected.", nil)
		}
		blocks, x := s.repo.UncoveredSafetyBlocks(ctx, tx, t.OrganizationID, id)
		if x != nil {
			return x
		}
		if blocks > 0 {
			return apperrors.Conflict("The asset has a safety block in force.", nil)
		}
		out, x = repo.VerifyAsset(ctx, tx, t.OrganizationID, id, in.ExpectedVersion, t.ActorID)
		if errors.Is(x, pgx.ErrNoRows) {
			return apperrors.Conflict("Version conflict.", nil)
		}
		if x != nil {
			return x
		}
		if x = s.assetHistory(ctx, tx, t, id, old.OperationalStatus, out.OperationalStatus, out.LifecycleStatus, "VERIFIED", out.Version, out); x != nil {
			return x
		}
		return s.record(ctx, tx, t, "asset.available.v1", "asset", id, out.Version,
			map[string]any{"assetId": id, "operationalStatus": out.OperationalStatus, "state": out.State, "reason": "VERIFIED"})
	})
	return out, e
}

// RejectAssetVerification returns an asset pending verification to DRAFT
// with the remediable issue recorded (the spec's remediable
// pending_verification outcome; ADR-017).
func (s *Service) RejectAssetVerification(ctx context.Context, t tenant.Context, id string, in models.VerificationInput) (models.Asset, error) {
	repo, e := s.verification()
	if e != nil {
		return models.Asset{}, e
	}
	if e := s.gate(s.o.Flags.Assets, true); e != nil {
		return models.Asset{}, e
	}
	old, e := s.GetAsset(ctx, t, id)
	if e != nil {
		return old, e
	}
	if in.ExpectedVersion <= 0 {
		return old, apperrors.BadRequest("expectedVersion is required.", nil)
	}
	reason := strings.TrimSpace(in.Reason)
	if reason == "" {
		return old, apperrors.Validation("A reason is required.", []apperrors.FieldViolation{{Field: "reason", Message: "Say what must be fixed."}})
	}
	if old.OperationalStatus != models.OpPendingVerification {
		return old, apperrors.Conflict("Only an asset pending verification can be rejected.", nil)
	}
	if old.VerificationSubmittedBy != nil && *old.VerificationSubmittedBy == t.ActorID {
		return old, errorcodes.Forbidden(errorcodes.ApprovalSelfDecisionForbidden, "You cannot decide on an asset you submitted for verification.")
	}
	var out models.Asset
	e = s.tx(ctx, func(tx pgx.Tx) error {
		var x error
		out, x = repo.RejectAssetVerification(ctx, tx, t.OrganizationID, id, in.ExpectedVersion, reason)
		if errors.Is(x, pgx.ErrNoRows) {
			return apperrors.Conflict("Version conflict.", nil)
		}
		if x != nil {
			return x
		}
		if x = s.assetHistory(ctx, tx, t, id, old.OperationalStatus, out.OperationalStatus, out.LifecycleStatus, "VERIFICATION_REJECTED", out.Version, map[string]any{"reason": reason}); x != nil {
			return x
		}
		return s.record(ctx, tx, t, "asset.verification_rejected.v1", "asset", id, out.Version,
			map[string]any{"assetId": id, "operationalStatus": out.OperationalStatus, "state": out.State, "reason": reason})
	})
	return out, e
}
