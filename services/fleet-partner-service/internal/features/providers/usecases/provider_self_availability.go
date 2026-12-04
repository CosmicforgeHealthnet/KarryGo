package usecases

import (
	"context"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/errorcodes"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

// Section 58.2 (X1): the provider themselves marks their membership
// TEMPORARILY_UNAVAILABLE and available again, through their owning
// provider service on the HMAC internal surface. These are thin wrappers:
// the move goes through the same SetTemporarilyUnavailable /
// ClearTemporaryUnavailability transition (matrix, history, audit, outbox)
// as the company routes; only the actor differs.

// providerSelfActorPrefix marks an actor ID as the provider acting for
// themselves through their owning service.
const providerSelfActorPrefix = "provider:"

// ProviderSelfTenant is the actor a provider self-service command runs as:
// the owning platform service acting for that provider. ActorID names the
// provider, so the audit record, history and unavailable_set_by show the
// provider themselves made the change.
func ProviderSelfTenant(organizationID, providerID, correlationID string) tenant.Context {
	return tenant.Context{OrganizationID: organizationID, ActorType: tenant.ActorTypePlatformService,
		ActorID: providerSelfActorPrefix + providerID, CorrelationID: correlationID}
}

// ProviderMarkUnavailable is the provider marking themselves temporarily
// unavailable (reason required, optional end time).
func (s *Service) ProviderMarkUnavailable(ctx context.Context, organizationID, membershipID, providerID, correlationID, reason string, until *time.Time, expectedVersion int64) error {
	return s.SetTemporarilyUnavailable(ctx, ProviderSelfTenant(organizationID, providerID, correlationID), membershipID, reason, until, expectedVersion)
}

// ProviderMarkAvailable is the provider returning themselves to ACTIVE. A
// provider may only clear an unavailability they set themselves; one set by
// their company stays until the company (or its end time) clears it.
func (s *Service) ProviderMarkAvailable(ctx context.Context, organizationID, membershipID, providerID, correlationID string, expectedVersion int64) error {
	self := ProviderSelfTenant(organizationID, providerID, correlationID)
	setBy, err := s.opts.Providers.UnavailabilitySetBy(ctx, organizationID, membershipID)
	if err != nil {
		return err
	}
	if setBy != "" && setBy != string(self.ActorType)+":"+self.ActorID {
		return errorcodes.Conflict(errorcodes.ProviderMembershipNotActive,
			"Your company marked you unavailable; ask your company to make you available again.")
	}
	return s.ClearTemporaryUnavailability(ctx, self, membershipID, expectedVersion)
}
