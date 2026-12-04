package retentionexec

import (
	"context"
	"fmt"

	"cosmicforge/logistics/services/fleet-partner-service/internal/database"
)

// Open obligations (spec 64.5). Retention must not remove or anonymize a
// record while the organization may still need it as evidence:
//
//   - CUSTOMER scope: an invoice of the customer that is not settled
//     (anything other than PAID, CANCELLED, CREDITED or WRITTEN_OFF) or that
//     was issued in a tax period that is still open. The period record is
//     fleet_partner_tax_periods (X2): an issue date with no CLOSED period
//     around it is in an open period;
//   - ORGANIZATION scope: an open claim or dispute (not SETTLED, CLOSED,
//     CANCELLED or REJECTED). Invoices are deliberately not an org-wide
//     blocker: an active organization issues invoices every month, which
//     would stop all organization-scoped retention permanently.
//
// Any other scope has no obligation source in this schema today. The check
// returns a human-readable blocker, or "" when retention may proceed.

const openInvoicePredicate = `(status NOT IN ('PAID','CANCELLED','CREDITED','WRITTEN_OFF')
	OR (issued_at IS NOT NULL AND NOT EXISTS (SELECT 1 FROM fleet_partner_tax_periods tp
		WHERE tp.organization_id = fleet_partner_invoices.organization_id AND tp.status = 'CLOSED'
		  AND tp.starts_at <= fleet_partner_invoices.issued_at AND tp.ends_at > fleet_partner_invoices.issued_at)))`

// OpenObligation reports what, if anything, keeps the scope's records.
func OpenObligation(ctx context.Context, q database.Querier, organizationID, scopeType, scopeReference string) (string, error) {
	switch scopeType {
	case "CUSTOMER":
		var n int
		if err := q.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_invoices WHERE organization_id=$1 AND customer_id=$2 AND `+openInvoicePredicate,
			organizationID, scopeReference).Scan(&n); err != nil {
			return "", fmt.Errorf("retentionexec: open invoices: %w", err)
		}
		if n > 0 {
			return fmt.Sprintf("%d invoice(s) of this customer are unsettled or in an open tax period", n), nil
		}
	case "ORGANIZATION":
		var claims int
		if err := q.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_claims WHERE organization_id=$1 AND status NOT IN ('SETTLED','CLOSED','CANCELLED','REJECTED')`,
			organizationID).Scan(&claims); err != nil {
			return "", fmt.Errorf("retentionexec: open claims: %w", err)
		}
		if claims > 0 {
			return fmt.Sprintf("%d open claim(s) or dispute(s) may need this record as evidence", claims), nil
		}
	}
	return "", nil
}
