package usecases

import (
	"context"
	"fmt"

	"cosmicforge/logistics/services/driver-service/driver/internal/features/identity/models"
	"cosmicforge/logistics/services/driver-service/internal/driverlink"
)

// backfillPage is how many mode accounts one page of the backfill reads.
const backfillPage = 200

// BackfillReport counts what one backfill pass did, per mode.
type BackfillReport struct {
	Line      driverlink.Line `json:"service_line"`
	Scanned   int             `json:"scanned"`
	Linked    int             `json:"linked"`
	Existing  int             `json:"already_linked"`
	Conflicts int             `json:"conflicts"`
	Skipped   int             `json:"skipped"`
}

func (r BackfillReport) String() string {
	return fmt.Sprintf("%s: scanned %d, linked %d, already linked %d, conflicts %d, skipped %d",
		r.Line, r.Scanned, r.Linked, r.Existing, r.Conflicts, r.Skipped)
}

// Backfill links every existing mode account to a driver account, matching by
// phone number first and email when an account has no phone. It is safe to
// run again: linked accounts are left alone, and it never changes or deletes
// a mode account. An account with neither identifier is skipped; one that
// cannot be linked cleanly is recorded in driver_link_conflicts.
func (s *Service) Backfill(ctx context.Context) ([]BackfillReport, error) {
	var reports []BackfillReport
	for _, line := range s.registry.Lines() {
		mode, _ := s.registry.Mode(line)
		report := BackfillReport{Line: line}
		after := ""
		for {
			accounts, err := mode.ListAccounts(ctx, after, backfillPage)
			if err != nil {
				return append(reports, report), fmt.Errorf("list %s accounts: %w", line, err)
			}
			for _, account := range accounts {
				report.Scanned++
				_, outcome, err := s.LinkAccount(ctx, line, account, models.LinkedByBackfill)
				switch {
				case err != nil:
					report.Skipped++
					s.log.Printf("driver link backfill: %s account %s skipped: %v", line, account.ProviderID, err)
				case outcome == LinkCreated:
					report.Linked++
				case outcome == LinkExisting:
					report.Existing++
				case outcome == LinkConflict:
					report.Conflicts++
				}
			}
			if len(accounts) < backfillPage {
				break
			}
			after = accounts[len(accounts)-1].ProviderID
		}
		reports = append(reports, report)
	}
	return reports, nil
}
