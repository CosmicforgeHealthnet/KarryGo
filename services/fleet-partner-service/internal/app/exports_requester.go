package app

import (
	"context"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/accesscontrol"
	exportsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/usecases"
	staffmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/models"
	staffrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/repositories"
)

// exportRequesterAuthority re-checks, at generation time, that the person
// who requested an export still holds its permissions (Section 66 EXP-001).
// It reads the membership and role bindings from PostgreSQL with no decision
// cache, so a role removed while the job was queued is seen at once.
type exportRequesterAuthority struct {
	members    *staffrepos.MemberRepository
	authorizer *accesscontrol.Authorizer
}

// NewExportRequesterAuthority builds the re-check over the staff tables.
func NewExportRequesterAuthority(pool *pgxpool.Pool) exportsusecases.RequesterAuthority {
	return exportRequesterAuthority{
		members:    staffrepos.NewMemberRepository(pool),
		authorizer: accesscontrol.NewAuthorizer(staffrepos.NewRoleRepository(pool), nil, 0),
	}
}

// organizationUserPrefix is the id prefix every organization user carries
// (staff repositories mint them with ids.New("ousr")). Workflow requesters
// ("privacy-worker", "admin-backoffice-service:<ref>") never do.
const organizationUserPrefix = "ousr_"

func (a exportRequesterAuthority) RequesterStillAuthorized(ctx context.Context, organizationID, requesterID, branchID string,
	permissions []string) (exportsusecases.RequesterDecision, error) {
	if !strings.HasPrefix(requesterID, organizationUserPrefix) {
		return exportsusecases.RequesterNotAPerson, nil
	}
	member, err := a.members.GetByID(ctx, organizationID, requesterID)
	if errors.Is(err, staffrepos.ErrNotFound) {
		return exportsusecases.RequesterRevoked, nil
	}
	if err != nil {
		return 0, err
	}
	if member.Status != staffmodels.UserStatusActive {
		return exportsusecases.RequesterRevoked, nil
	}
	// A branch-confined member cannot receive an organization-wide file, nor
	// a file for a branch they no longer have.
	if len(member.PermittedBranchIDs) > 0 {
		allowed := false
		for _, id := range member.PermittedBranchIDs {
			allowed = allowed || (branchID != "" && id == branchID)
		}
		if !allowed {
			return exportsusecases.RequesterRevoked, nil
		}
	}
	for _, permission := range permissions {
		decision, err := a.authorizer.Authorize(ctx, organizationID, requesterID, member.RoleVersion, permission,
			accesscontrol.Target{BranchID: branchID})
		if err != nil {
			return 0, err
		}
		if !decision.Allowed {
			return exportsusecases.RequesterRevoked, nil
		}
	}
	return exportsusecases.RequesterAuthorized, nil
}
