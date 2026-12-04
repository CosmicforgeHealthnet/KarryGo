package usecases

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
	"cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/audit"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/stepup"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
	"cosmicforge/logistics/shared/go/apperrors"
)

// Tax periods (spec 64.5, X2). Each organization's tax periods are its
// calendar months in its own timezone; a month is OPEN until someone with
// tax_periods.close closes it, which is audited, step-up protected and
// final. Nothing may be posted into a closed period: issuing, crediting,
// voiding and writing off check the real record, and so does retention.

// ErrCodeTaxPeriodClosed is the domain error code for a posting into a
// closed period.
const ErrCodeTaxPeriodClosed = "tax_period_closed"

func (s *Service) organizationLocation(ctx context.Context, organizationID string) *time.Location {
	tz, err := s.o.Store.OrganizationTimezone(ctx, organizationID)
	if err != nil || tz == "" {
		return time.UTC
	}
	loc, err := time.LoadLocation(tz)
	if err != nil {
		return time.UTC
	}
	return loc
}

// ListTaxPeriods returns the stored periods (closed ones and any opened
// row), newest first, plus the current open period, which has no row until
// it is closed.
func (s *Service) ListTaxPeriods(ctx context.Context, t tenant.Context) (map[string]any, error) {
	if err := s.gate(s.o.Flags.Invoices, false); err != nil {
		return nil, err
	}
	periods, err := s.o.Store.ListTaxPeriods(ctx, t.OrganizationID)
	if err != nil {
		return nil, err
	}
	loc := s.organizationLocation(ctx, t.OrganizationID)
	current := models.TaxPeriodKeyAt(s.o.Now(), loc)
	return map[string]any{"periods": periods, "currentPeriodKey": current, "timezone": loc.String()}, nil
}

// CloseTaxPeriod closes one period. Only a period that has ended may be
// closed (so "now" is never in a closed period), the reason is required,
// and a closed period stays closed.
func (s *Service) CloseTaxPeriod(ctx context.Context, t tenant.Context, key string, in models.TaxPeriodCloseInput) (models.TaxPeriod, error) {
	if err := s.gate(s.o.Flags.Invoices, true); err != nil {
		return models.TaxPeriod{}, err
	}
	reason := strings.TrimSpace(in.Reason)
	if len(reason) < 3 || len(reason) > 500 {
		return models.TaxPeriod{}, apperrors.Validation("A reason of 3-500 characters is required to close a tax period.",
			[]apperrors.FieldViolation{{Field: "reason", Message: "Required, 3-500 characters."}})
	}
	loc := s.organizationLocation(ctx, t.OrganizationID)
	starts, ends, err := models.TaxPeriodBounds(key, loc)
	if err != nil {
		return models.TaxPeriod{}, apperrors.Validation("The tax period must be YYYY-MM.",
			[]apperrors.FieldViolation{{Field: "periodKey", Message: "Must be YYYY-MM."}})
	}
	if s.o.Now().Before(ends) {
		return models.TaxPeriod{}, apperrors.New(http.StatusConflict, "tax_period_not_ended", "A tax period can be closed only after it has ended.", nil)
	}
	stepUp := stepup.VerifiedReference(ctx)
	var out models.TaxPeriod
	err = s.tx(ctx, func(tx pgx.Tx) error {
		closed, err := s.o.Store.CloseTaxPeriod(ctx, tx, t.OrganizationID, key, starts, ends, t.ActorID, reason, stepUp)
		if errors.Is(err, models.ErrTaxPeriodAlreadyClosed) {
			return apperrors.New(http.StatusConflict, ErrCodeTaxPeriodClosed, "This tax period is already closed.", nil)
		} else if err != nil {
			return err
		}
		entry := audit.EntryFromTenant(t, "tax_period.closed", "tax_period", closed.ID)
		entry.Reason = reason
		entry.PreviousValues = map[string]any{"status": models.TaxPeriodOpen}
		entry.NewValues = map[string]any{"status": models.TaxPeriodClosed, "periodKey": key}
		if err := s.o.Audit.Record(ctx, tx, entry); err != nil {
			return err
		}
		if s.o.Events != nil {
			if err := s.o.Events.Publish(ctx, tx, "tax_period.closed.v1", "tax_period", closed.ID, closed.Version, t.OrganizationID, t.CorrelationID,
				map[string]any{"taxPeriodId": closed.ID, "periodKey": key, "startsAt": starts, "endsAt": ends, "closedBy": t.ActorID}); err != nil {
				return err
			}
		}
		out = closed
		return nil
	})
	return out, err
}

// ensurePostingPeriodOpen refuses a posting dated at when that instant lies
// in a closed tax period.
func (s *Service) ensurePostingPeriodOpen(ctx context.Context, q database.Querier, organizationID string, at time.Time) error {
	key, err := s.o.Store.ClosedTaxPeriodAt(ctx, q, organizationID, at)
	if err != nil {
		return err
	}
	if key != "" {
		return apperrors.New(http.StatusConflict, ErrCodeTaxPeriodClosed, "Tax period "+key+" is closed; nothing can be posted into it.", nil)
	}
	return nil
}

// ensureInvoicePeriodOpen refuses changing an invoice whose issue date lies
// in a closed period. Crediting such an invoice stays possible: the credit
// note is dated now, in the open period.
func (s *Service) ensureInvoicePeriodOpen(ctx context.Context, q database.Querier, organizationID, invoiceID string) error {
	issued, err := s.o.Store.InvoiceIssuedAt(ctx, q, organizationID, invoiceID)
	if err != nil || issued == nil {
		return err
	}
	key, err := s.o.Store.ClosedTaxPeriodAt(ctx, q, organizationID, *issued)
	if err != nil {
		return err
	}
	if key != "" {
		return apperrors.New(http.StatusConflict, ErrCodeTaxPeriodClosed,
			"The invoice was issued in closed tax period "+key+"; issue a credit note in the open period instead.", nil)
	}
	return nil
}
