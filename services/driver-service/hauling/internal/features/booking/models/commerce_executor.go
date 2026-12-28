package bookingmodels

// CommerceDeliveryExecutor is who completed a Vendor commerce delivery: an
// independent provider (paid directly by Wallet's delivery release) or an
// organization-managed one (settled through Fleet; never paid directly).
//
// It is read from the booking's own persisted execution binding, fixed when
// the job was executed, never from a live Fleet lookup that an outage could
// turn into "independent".
type CommerceDeliveryExecutor struct {
	ProviderID     string
	Managed        bool
	OrganizationID string
	MembershipID   string
}
