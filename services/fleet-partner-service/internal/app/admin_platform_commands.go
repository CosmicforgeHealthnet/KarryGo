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
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// AdminCommandExecutor builds Fleet's admin command executor with the spec
// 60.7 platform commands wired to the organization lifecycle and exports.
func AdminCommandExecutor(organizations *orgusecases.Service, exports *exportsusecases.Service) admininvestigations.Executor {
	executor := admininvestigations.Executor{}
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
