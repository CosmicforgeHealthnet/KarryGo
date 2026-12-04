package usecases

import (
	"context"
	"strings"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// EventProviderBranchChanged is the Section 61.2 provider_branch.changed
// event (carrying the .v1 suffix every current event name carries until the
// ADR-005 rename) announced whenever a
// provider's branch placements change.
const EventProviderBranchChanged = "provider_branch.changed.v1"

// AssignBranchInput places a provider at a branch.
type AssignBranchInput struct {
	Tenant       tenant.Context
	MembershipID string
	BranchID     string
	Primary      bool
}

// AssignBranchResult reports the active placements after the command and
// whether anything changed (an identical repeat changes nothing).
type AssignBranchResult struct {
	MembershipID string                    `json:"membershipId"`
	HomeBranchID *string                   `json:"homeBranchId"`
	Assignments  []models.BranchAssignment `json:"assignments"`
	Changed      bool                      `json:"changed"`
}

// AssignBranch places the provider at a branch (POST /providers/{id}/branches).
//
// A primary placement replaces the previous primary: the old primary row is
// ended and, if the new branch already had a secondary placement, that row
// is ended too and reopened as primary, so history keeps both facts. The
// membership's home_branch_id always equals the active primary. Repeating
// the same command is a no-op (no new row, no event).
func (s *Service) AssignBranch(ctx context.Context, input AssignBranchInput) (*AssignBranchResult, error) {
	input.BranchID = strings.TrimSpace(input.BranchID)
	if input.BranchID == "" {
		return nil, apperrors.Validation("A branch is required.",
			[]apperrors.FieldViolation{{Field: "branchId", Message: "Required."}})
	}
	membership, err := s.VisibleMembership(ctx, input.Tenant, input.MembershipID)
	if err != nil {
		return nil, err
	}
	if !membershipOpen(membership.Status) {
		return nil, errorcodes.Conflict(errorcodes.ProviderMembershipNotActive, "This provider is no longer with the organization.")
	}
	if !input.Tenant.BranchPermitted(input.BranchID) {
		return nil, apperrors.Validation("The selected branch is not available.",
			[]apperrors.FieldViolation{{Field: "branchId", Message: "Unknown branch."}})
	}
	result := &AssignBranchResult{MembershipID: membership.ID}
	err = database.WithinTx(ctx, s.opts.Pool, func(tx pgx.Tx) error {
		if _, err := s.opts.Providers.GetMembershipForUpdate(ctx, tx, input.Tenant.OrganizationID, membership.ID); err != nil {
			return err
		}
		var active bool
		if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM fleet_partner_branches
			WHERE organization_id = $1 AND id = $2 AND status = 'ACTIVE')`, input.Tenant.OrganizationID, input.BranchID).Scan(&active); err != nil {
			return err
		}
		if !active {
			return apperrors.Validation("The selected branch is not available.",
				[]apperrors.FieldViolation{{Field: "branchId", Message: "Unknown branch."}})
		}
		changed, err := s.placeAtBranch(ctx, tx, input.Tenant, membership.ID, input.BranchID, input.Primary)
		if err != nil {
			return err
		}
		result.Changed = changed
		current, err := s.opts.Providers.ActiveBranchAssignments(ctx, tx, input.Tenant.OrganizationID, membership.ID)
		if err != nil {
			return err
		}
		result.Assignments = current
		home := membership.HomeBranchID
		for _, a := range current {
			if a.IsPrimary {
				branch := a.BranchID
				home = &branch
			}
		}
		result.HomeBranchID = home
		if !changed {
			return nil
		}
		version := membership.Version
		if input.Primary && (membership.HomeBranchID == nil || *membership.HomeBranchID != input.BranchID) {
			if version, err = s.opts.Providers.SetHomeBranch(ctx, tx, input.Tenant.OrganizationID, membership.ID, &input.BranchID); err != nil {
				return err
			}
		}
		entry := audit.EntryFromTenant(input.Tenant, "provider.branch_changed", "provider_membership", membership.ID)
		entry.PreviousValues = map[string]any{"homeBranchId": membership.HomeBranchID}
		entry.NewValues = map[string]any{"branchId": input.BranchID, "primary": input.Primary, "homeBranchId": home}
		if err := s.opts.Audit.Record(ctx, tx, entry); err != nil {
			return err
		}
		branchIDs := make([]string, 0, len(current))
		for _, a := range current {
			branchIDs = append(branchIDs, a.BranchID)
		}
		return s.opts.Events.Publish(ctx, tx, EventProviderBranchChanged, "provider_membership", membership.ID,
			version, input.Tenant.OrganizationID, input.Tenant.CorrelationID, map[string]any{
				"membershipId": membership.ID, "branchId": input.BranchID, "primary": input.Primary,
				"homeBranchId": home, "activeBranchIds": branchIDs})
	})
	if err != nil {
		return nil, err
	}
	return result, nil
}

// placeAtBranch applies one placement inside tx and reports whether a row
// changed. It does not touch home_branch_id; callers sync it.
func (s *Service) placeAtBranch(ctx context.Context, tx pgx.Tx, t tenant.Context, membershipID, branchID string, primary bool) (bool, error) {
	current, err := s.opts.Providers.ActiveBranchAssignments(ctx, tx, t.OrganizationID, membershipID)
	if err != nil {
		return false, err
	}
	now := s.opts.Now().UTC()
	var atBranch, oldPrimary *models.BranchAssignment
	for i := range current {
		if current[i].BranchID == branchID {
			atBranch = &current[i]
		}
		if current[i].IsPrimary {
			oldPrimary = &current[i]
		}
	}
	if atBranch != nil && (atBranch.IsPrimary == primary || (!primary && atBranch.IsPrimary)) {
		// Already placed there; asking for "secondary" at the primary branch
		// does not demote it (that would leave the provider with no home).
		return false, nil
	}
	if primary {
		if oldPrimary != nil {
			if err := s.opts.Providers.EndBranchAssignment(ctx, tx, t.OrganizationID, oldPrimary.ID, now); err != nil {
				return false, err
			}
		}
		if atBranch != nil {
			if err := s.opts.Providers.EndBranchAssignment(ctx, tx, t.OrganizationID, atBranch.ID, now); err != nil {
				return false, err
			}
		}
	}
	return true, s.opts.Providers.InsertBranchAssignment(ctx, tx, &models.BranchAssignment{OrganizationID: t.OrganizationID,
		MembershipID: membershipID, BranchID: branchID, StartsAt: now, IsPrimary: primary, CreatedBy: t.ActorID})
}

func membershipOpen(status string) bool {
	switch status {
	case models.StatusRemoved, models.StatusCancelled, models.StatusDeclined, models.StatusExpired:
		return false
	}
	return true
}
