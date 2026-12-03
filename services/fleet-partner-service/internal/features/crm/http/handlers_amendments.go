package http

import (
	"time"

	"github.com/gin-gonic/gin"

	"cosmicforge/logistics/shared/go/apperrors"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/crm/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/respond"
)

type createContractAmendmentRequest struct {
	EffectiveFrom      string         `json:"effectiveFrom"`
	EffectiveTo        string         `json:"effectiveTo"`
	ServiceScope       models.JSONMap `json:"serviceScope"`
	CommercialSnapshot models.JSONMap `json:"commercialSnapshot"`
	RenewalTerms       models.JSONMap `json:"renewalTerms"`
	TerminationTerms   models.JSONMap `json:"terminationTerms"`
	Reason             string         `json:"reason"`
	ExpectedVersion    int64          `json:"expectedVersion"`
}

// createContractAmendment serves POST /contracts/:contractId/amendments (W4).
func (h *Handler) createContractAmendment(c *gin.Context) {
	t, ok := requireTenant(c)
	if !ok || !h.authorize(c, &t, PermissionContractsManage) {
		return
	}
	var body createContractAmendmentRequest
	if !bindJSON(c, &body) {
		return
	}
	effectiveFrom, err := time.Parse(time.RFC3339, body.EffectiveFrom)
	if err != nil {
		respond.Error(c, apperrors.BadRequest("effectiveFrom must be an RFC 3339 timestamp.", nil))
		return
	}
	input := usecases.CreateContractAmendmentInput{
		EffectiveFrom: effectiveFrom, ServiceScope: body.ServiceScope,
		CommercialSnapshot: body.CommercialSnapshot, RenewalTerms: body.RenewalTerms,
		TerminationTerms: body.TerminationTerms, Reason: body.Reason,
		ExpectedVersion: expectedVersion(c, body.ExpectedVersion),
		IdempotencyKey:  idempotencyKey(c), CorrelationID: correlationID(c),
	}
	if body.EffectiveTo != "" {
		parsed, parseErr := time.Parse(time.RFC3339, body.EffectiveTo)
		if parseErr != nil {
			respond.Error(c, apperrors.BadRequest("effectiveTo must be an RFC 3339 timestamp.", nil))
			return
		}
		input.EffectiveTo = &parsed
	}
	amendment, err := h.service.CreateContractAmendment(c.Request.Context(), t, c.Param("contractId"), input)
	if err != nil {
		respond.Error(c, err)
		return
	}
	respond.Created(c, NewContractAmendmentView(amendment))
}

// activateContractAmendment serves
// POST /contracts/:contractId/amendments/:amendmentId/activate (W4).
func (h *Handler) activateContractAmendment(c *gin.Context) {
	t, ok := requireTenant(c)
	if !ok || !h.authorize(c, &t, PermissionContractsActivate) {
		return
	}
	var body activateContractRequest
	if !bindJSON(c, &body) {
		return
	}
	contract, version, err := h.service.ActivateContractAmendment(c.Request.Context(), t,
		c.Param("contractId"), c.Param("amendmentId"), usecases.ActivateContractAmendmentInput{
			SignatoryReferences: body.SignatoryReferences,
			ExpectedVersion:     expectedVersion(c, body.ExpectedVersion),
			IdempotencyKey:      idempotencyKey(c), CorrelationID: correlationID(c),
		})
	if err != nil {
		respond.Error(c, err)
		return
	}
	respond.OK(c, activateContractResponse{Contract: NewContractView(contract), ActiveVersion: NewContractVersionView(version)})
}
