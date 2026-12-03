package usecases

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/features/governance/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
)

// departureMinimisedTables are the organization-held personal fields a
// departed provider no longer needs: invitation contact details and leave
// reasons (plus MEDICAL restricted notes). The employee number, the
// membership row, payroll, assignments, trips and safety records stay: they
// are what the organization's financial, safety and audit history points at,
// and the platform identity belongs to the provider service.
var departureMinimisedTables = map[string]bool{"fleet_partner_provider_invitations": true, "fleet_partner_leave_records": true}

// providerRecordMinimumDays is the platform floor of PROVIDER_RECORD, used
// when no retention reader is wired.
const providerRecordMinimumDays = 365

// DeparturePassResult reports one minimisation pass.
type DeparturePassResult struct {
	Considered, Minimised, SkippedRetention, SkippedLegalHold int
}

// RunProviderDepartureMinimisation minimises the organization-held personal
// fields of REMOVED provider memberships once the organization's
// PROVIDER_RECORD retention has elapsed and no legal hold covers the
// provider (PROVIDER_DEPARTURE_MINIMISATION_ENABLED).
func (s *Service) RunProviderDepartureMinimisation(ctx context.Context, limit int) (DeparturePassResult, error) {
	var result DeparturePassResult
	if s.o.Flags.KillSwitch {
		return result, nil
	}
	if limit <= 0 {
		limit = defaultErasureBatchSize
	}
	floor := s.o.Now().Add(-providerRecordMinimumDays * 24 * time.Hour)
	candidates, err := s.o.Store.DepartedMemberships(ctx, floor, limit)
	if err != nil {
		return result, err
	}
	for _, d := range candidates {
		result.Considered++
		days := providerRecordMinimumDays
		if s.o.PrivacyRetention != nil {
			values, err := s.o.PrivacyRetention.Read(ctx, nil, d.OrganizationID, []string{"PROVIDER_RECORD"})
			if err != nil {
				return result, err
			}
			if v, ok := values["PROVIDER_RECORD"]; ok && v.RetentionDays > days {
				days = v.RetentionDays
			}
		}
		if s.o.Now().Before(d.RemovedAt.Add(time.Duration(days) * 24 * time.Hour)) {
			result.SkippedRetention++
			continue
		}
		minimised := false
		err := s.o.Store.WithinTx(ctx, func(tx pgx.Tx) error {
			holds, err := s.o.Store.ActiveHolds(ctx, tx, d.OrganizationID, "PROVIDER", d.ID)
			if err != nil || len(holds) > 0 {
				if err == nil {
					result.SkippedLegalHold++
				}
				return err
			}
			ok, err := s.o.Store.MarkMinimised(ctx, tx, d.OrganizationID, d.ID)
			if err != nil || !ok {
				return err
			}
			fields := 0
			for _, target := range models.TargetsFor("PROVIDER") {
				if !departureMinimisedTables[target.Table] {
					continue
				}
				erased, err := s.o.Store.EraseTarget(ctx, tx, d.OrganizationID, target, d.ID, 10000)
				if err != nil {
					return err
				}
				fields += len(erased) * len(target.Erase)
			}
			notes, err := s.o.Store.EraseMedicalNotes(ctx, tx, d.OrganizationID, d.ID, "provider departure minimisation", 10000)
			if err != nil {
				return err
			}
			fields += len(notes)
			t := systemTenant(d.OrganizationID, d.ID)
			t.ActorID = "departure-minimisation"
			entry := audit.EntryFromTenant(t, "provider.departure_data_minimised", "provider_membership", d.ID)
			entry.NewValues = map[string]any{"fieldsMinimised": fields, "retentionDays": days}
			if err := s.audit.Record(ctx, tx, entry); err != nil {
				return err
			}
			minimised = true
			if s.o.Events == nil {
				return nil
			}
			return s.o.Events.Publish(ctx, tx, "provider.departure_data_minimised.v1", "provider_membership", d.ID, 1, d.OrganizationID, d.ID,
				map[string]any{"membershipId": d.ID, "fieldsMinimised": fields})
		})
		if err != nil {
			return result, err
		}
		if minimised {
			result.Minimised++
		}
	}
	return result, nil
}
