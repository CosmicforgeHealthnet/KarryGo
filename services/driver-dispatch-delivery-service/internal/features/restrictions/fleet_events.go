package restrictions

import (
	"context"
	"errors"

	"cosmicforge/logistics/shared/go/fleetevents"
)

// FleetEventApplier writes a Fleet eligibility event (organization
// suspended/restricted/reinstated, provider membership suspended/ended/
// reactivated, asset blocked/returned) into this projection, so the gates
// that already consult it stop matching and assigning the subject.
//
// The operation reference is derived from Fleet's eventId and the source
// version from the aggregate version, so a redelivery is deduplicated by the
// projection itself and an older event never overwrites a newer one.
func (s *Service) FleetEventApplier() fleetevents.RestrictionApplier {
	return func(ctx context.Context, d fleetevents.RestrictionDecision) error {
		command := Command{
			OperationReference: d.OperationReference,
			OrganizationID:     d.OrganizationID,
			SubjectType:        d.SubjectType,
			SubjectReference:   d.SubjectReference,
			ReasonCode:         d.ReasonCode,
			SourceReference:    d.SourceReference,
			SourceVersion:      d.SourceVersion,
		}
		var err error
		if d.State == fleetevents.StateApplied {
			_, err = s.Apply(ctx, command)
		} else {
			_, err = s.Clear(ctx, command)
		}
		switch {
		case err == nil:
			return nil
		case errors.Is(err, ErrNotFound) && d.State == fleetevents.StateCleared:
			// Nothing was ever restricted, so there is nothing to clear.
			return nil
		case errors.Is(err, ErrConflict), errors.Is(err, ErrInvalid):
			return fleetevents.Permanent(err)
		}
		return err
	}
}
