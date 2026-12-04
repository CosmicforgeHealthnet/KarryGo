package http

import (
	"context"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenantcmd"
	"cosmicforge/logistics/shared/go/apperrors"
)

// TaxPeriodService is the X2 tax-period slice (spec 64.5).
type TaxPeriodService interface {
	ListTaxPeriods(ctx context.Context, t tenant.Context) (map[string]any, error)
	CloseTaxPeriod(ctx context.Context, t tenant.Context, key string, in models.TaxPeriodCloseInput) (models.TaxPeriod, error)
}

// taxPeriodRoutes list and close tax periods. Closing is final, audited
// and step-up protected (finance.tax_period.close).
func taxPeriodRoutes() []Route {
	return []Route{
		{"GET", "/tax-periods", "listTaxPeriods", "tax_periods.read", "INVOICES_ENABLED", "corporate", false, false},
		{"POST", "/tax-periods/:periodKey/close", "closeTaxPeriod", "tax_periods.close", "INVOICES_ENABLED", "corporate", true, false},
	}
}

func (h *Handler) taxPeriods(c *gin.Context, t tenant.Context, r Route) (any, error, bool) {
	if r.OperationID != "listTaxPeriods" && r.OperationID != "closeTaxPeriod" {
		return nil, nil, false
	}
	s, ok := h.s.(TaxPeriodService)
	if !ok {
		return nil, apperrors.Unavailable("Tax periods are unavailable.", nil), true
	}
	if r.OperationID == "listTaxPeriods" {
		v, err := s.ListTaxPeriods(c, t)
		return v, err, true
	}
	var in models.TaxPeriodCloseInput
	if !tenantcmd.Bind(c, &in) {
		return nil, tenantcmd.ErrBound, true
	}
	v, err := s.CloseTaxPeriod(c, t, c.Param("periodKey"), in)
	return v, err, true
}
