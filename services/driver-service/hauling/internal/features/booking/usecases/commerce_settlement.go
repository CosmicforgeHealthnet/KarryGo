package bookingusecases

import (
	"context"
	"strings"

	"cosmicforge/logistics/shared/go/apperrors"

	bookingmodels "cosmicforge/logistics/services/driver-service/hauling/internal/features/booking/models"
)

// settleCommerceDelivery pays a completed Vendor commerce delivery.
//
// The executor must be known before Wallet will release: an unreadable one is
// deferred rather than defaulted to independent, because paying the wrong
// party cannot be taken back and a deferred release can. An
// organization-managed provider is never paid directly: recording the
// executor closes Wallet's direct path for good and Fleet settles the split
// through the managed commerce release.
func (s *BookingService) settleCommerceDelivery(ctx context.Context, b bookingmodels.Booking, parentID string, vendorIDs []string) error {
	if s.commerceSettlement == nil {
		return apperrors.Unavailable("Commerce settlement authority is unavailable.", nil)
	}
	reader, ok := s.bookings.(commerceExecutionReader)
	if !ok {
		return apperrors.Unavailable("Commerce delivery executor is unavailable.", nil)
	}
	executor, found, err := reader.CommerceDeliveryExecution(ctx, b.ID)
	if err != nil {
		return err
	}
	if !found {
		return apperrors.Unavailable("Commerce delivery executor is not yet known.", nil)
	}
	// The provider recorded on the completed job did the work; after a
	// recovery replacement that is not the provider who first accepted.
	providerID := strings.TrimSpace(executor.ProviderID)
	if providerID == "" && b.ProviderID != nil {
		providerID = strings.TrimSpace(*b.ProviderID)
	}
	if providerID == "" {
		return apperrors.Unavailable("Commerce provider settlement identity is unavailable.", nil)
	}
	executor.ProviderID = providerID
	for _, vendorID := range vendorIDs {
		if err = s.commerceSettlement.SetCommerceDeliveryExecutor(ctx, vendorID, executor); err != nil {
			return err
		}
		if executor.Managed {
			continue
		}
		if err = s.commerceSettlement.ReleaseCommerceDelivery(ctx, parentID, vendorID, providerID, b.ID); err != nil {
			return err
		}
	}
	return nil
}
