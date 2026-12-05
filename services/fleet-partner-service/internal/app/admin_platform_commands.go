package app

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/admininvestigations"
	exportsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/models"
	exportsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/exports/usecases"
	orgusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/organizations/usecases"
	providerusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/providers/usecases"
	staffusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/staff/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/concurrency"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// AdminCommandExecutor builds Fleet's admin command executor with the spec
// 60.7 platform commands wired to the organization lifecycle and exports.
func AdminCommandExecutor(organizations *orgusecases.Service, exports *exportsusecases.Service, memberships ...MembershipServices) admininvestigations.Executor {
	executor := admininvestigations.Executor{}
	if len(memberships) > 0 && memberships[0].Staff != nil && memberships[0].Providers != nil {
		executor.Memberships = adminMembershipLifecycle{memberships[0]}
	}
	if organizations != nil {
		executor.Organizations = adminOrganizationLifecycle{organizations}
	}
	if exports != nil {
		executor.Exports = adminAuditExporter{exports}
	}
	return executor
}

type adminOrganizationLifecycle struct{ svc *orgusecases.Service }

func (a adminOrganizationLifecycle) TransitionTx(ctx context.Context, tx pgx.Tx, organizationID, targetStatus, reasonCode, staffRef, decisionID string) error {
	err := a.svc.TransitionTx(ctx, tx, orgusecases.TransitionInput{
		Tenant: tenant.Context{
			OrganizationID: organizationID,
			ActorType:      tenant.ActorTypePlatformService,
			ActorID:        "admin-backoffice-service:" + staffRef,
			CorrelationID:  decisionID,
		},
		OrganizationID: organizationID,
		TargetStatus:   targetStatus,
		ReasonCode:     reasonCode,
	})
	var appErr *apperrors.Error
	if errors.As(err, &appErr) && appErr.Status == 409 {
		return admininvestigations.ErrTransitionRefused
	}
	return err
}

// MembershipServices are the staff and provider-membership state machines the
// SUSPEND_MEMBERSHIP / REINSTATE_MEMBERSHIP commands drive.
type MembershipServices struct {
	Staff     *staffusecases.Service
	Providers *providerusecases.Service
}

type adminMembershipLifecycle struct{ svc MembershipServices }

func adminTenant(organizationID, staffRef, decisionID string) tenant.Context {
	return tenant.Context{
		OrganizationID: organizationID,
		ActorType:      tenant.ActorTypePlatformService,
		ActorID:        "admin-backoffice-service:" + staffRef,
		CorrelationID:  decisionID,
	}
}

func membershipError(err error) error {
	if err == nil {
		return nil
	}
	if errors.Is(err, concurrency.ErrVersionMismatch) {
		return admininvestigations.ErrVersionConflict
	}
	var appErr *apperrors.Error
	if errors.As(err, &appErr) && appErr.Status == 409 {
		return admininvestigations.ErrTransitionRefused
	}
	return err
}

func (a adminMembershipLifecycle) ChangeStaffStatusTx(ctx context.Context, tx pgx.Tx, organizationID, memberID, status, reasonCode, staffRef, decisionID string, expectedVersion int64) error {
	return membershipError(a.svc.Staff.ChangeStaffStatusTx(ctx, tx, staffusecases.ChangeStatusInput{
		Tenant: adminTenant(organizationID, staffRef, decisionID), MemberID: memberID, Status: status,
		ReasonCode: reasonCode, ExpectedVersion: expectedVersion,
	}))
}

func (a adminMembershipLifecycle) ChangeProviderMembershipTx(ctx context.Context, tx pgx.Tx, organizationID, membershipID, status, reasonCode, staffRef, decisionID string, expectedVersion int64) error {
	return membershipError(a.svc.Providers.ChangeStatusTx(ctx, tx, providerusecases.ChangeStatusInput{
		Tenant: adminTenant(organizationID, staffRef, decisionID), MembershipID: membershipID, TargetStatus: status,
		ReasonCode: reasonCode, ExpectedVersion: expectedVersion,
	}))
}

type adminAuditExporter struct{ svc *exportsusecases.Service }

func (a adminAuditExporter) RequestAuditExport(ctx context.Context, organizationID, periodStart, periodEnd, key, staffRef string) (string, error) {
	start, err := time.Parse("2006-01-02", periodStart)
	if err != nil {
		return "", err
	}
	end, err := time.Parse("2006-01-02", periodEnd)
	if err != nil {
		return "", err
	}
	job, err := a.svc.RequestSystemExport(ctx, organizationID, exportsmodels.TypeAuditEvents, map[string]any{
		"from": start.UTC().Format(time.RFC3339),
		"to":   end.UTC().AddDate(0, 0, 1).Format(time.RFC3339), // whole end day
	}, key, "admin-backoffice-service:"+staffRef)
	if err != nil {
		return "", err
	}
	return job.ID, nil
}
