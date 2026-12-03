package supportusecases

import (
	"context"
	"strings"

	supportmodels "cosmicforge/logistics/services/support-dispute-service/internal/features/support/models"
	"cosmicforge/logistics/shared/go/apperrors"
)

// GetOrganizationComplaint is fleet-partner-service's narrow read of one
// complaint (W8, gap 60-4). It answers only for a complaint that carries the
// calling organization's context: a complaint with no organization, or with
// another organization's, is reported as not found, so an organization
// cannot probe for the existence of complaints that are not its own.
func (s *SupportService) GetOrganizationComplaint(ctx context.Context, id, organizationID string) (supportmodels.Complaint, error) {
	organizationID = strings.TrimSpace(organizationID)
	if organizationID == "" {
		return supportmodels.Complaint{}, apperrors.BadRequest("X-Organization-ID is required.", nil)
	}
	complaint, err := s.repo.GetComplaintByID(ctx, id)
	if err != nil {
		return supportmodels.Complaint{}, err
	}
	if complaint.OrganizationReference == nil || *complaint.OrganizationReference != organizationID {
		return supportmodels.Complaint{}, apperrors.NotFound("Complaint not found.", nil)
	}
	return complaint, nil
}
