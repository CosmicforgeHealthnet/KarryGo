package integration_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	financeopsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/repositories"
	financeopsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/retentionexec"
	"cosmicforge/logistics/shared/go/apperrors"
)

// TestX2TaxPeriodsAreRealRecords covers spec 64.5 with the X2 tax-period
// record: only an ended period closes, with a reason, audited and announced,
// exactly once and for good; an invoice issued in a closed period cannot be
// voided (a credit note in the open period still can); nothing is posted
// into a closed period; and retention keeps a customer's records while an
// invoice of theirs sits in any period that is not closed.
func TestX2TaxPeriodsAreRealRecords(t *testing.T) {
	pool := testPool(t)
	scope, branch, customer := section2223Scope(t, pool)
	ctx := context.Background()
	svc := financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool),
		Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Media: section2223Media{}, Wallet: &sectionPosting{},
		Approvals: stubApprovals{}, Flags: financeopsmodels.Flags{Invoices: true, Receivables: true}})
	approver := scope
	approver.ActorID, approver.OrganizationUserID = ids.New("usr"), "approver"
	issue := func() map[string]any {
		t.Helper()
		inv, err := svc.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN",
			DueDate: time.Now().UTC().AddDate(0, 0, 10), Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Run", Quantity: 1, UnitAmountMinor: 5000}}})
		if err != nil {
			t.Fatal(err)
		}
		if inv, err = svc.SubmitInvoice(ctx, scope, inv["id"].(string), v64(inv, "version")); err != nil {
			t.Fatal(err)
		}
		if inv, err = svc.ApproveInvoice(ctx, approver, inv["id"].(string), v64(inv, "version")); err != nil {
			t.Fatal(err)
		}
		if inv, err = svc.IssueInvoice(ctx, approver, inv["id"].(string), v64(inv, "version")); err != nil {
			t.Fatal(err)
		}
		return inv
	}
	code := func(err error) string {
		var appErr *apperrors.Error
		if errors.As(err, &appErr) {
			return string(appErr.Code)
		}
		return ""
	}

	listed, err := svc.ListTaxPeriods(ctx, scope)
	if err != nil {
		t.Fatal(err)
	}
	loc, _ := time.LoadLocation(listed["timezone"].(string))
	now := time.Now()
	current := financeopsmodels.TaxPeriodKeyAt(now, loc)
	lastMonth := financeopsmodels.TaxPeriodKeyAt(time.Date(now.In(loc).Year(), now.In(loc).Month(), 1, 12, 0, 0, 0, loc).AddDate(0, -1, 0), loc)
	twoMonthsAgo := financeopsmodels.TaxPeriodKeyAt(time.Date(now.In(loc).Year(), now.In(loc).Month(), 1, 12, 0, 0, 0, loc).AddDate(0, -2, 0), loc)
	if listed["currentPeriodKey"] != current {
		t.Fatalf("current period = %v, want %s", listed["currentPeriodKey"], current)
	}
	lastStart, _, _ := financeopsmodels.TaxPeriodBounds(lastMonth, loc)
	olderStart, _, _ := financeopsmodels.TaxPeriodBounds(twoMonthsAgo, loc)

	// Invoice A, issued (back-dated) in last month.
	a := issue()
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_invoices SET issued_at=$2 WHERE id=$1`, a["id"], lastStart.Add(48*time.Hour)); err != nil {
		t.Fatal(err)
	}

	// Closing rules.
	if _, err := svc.CloseTaxPeriod(ctx, scope, current, financeopsmodels.TaxPeriodCloseInput{Reason: "month end"}); code(err) != "tax_period_not_ended" {
		t.Fatalf("closing the running period = %v", err)
	}
	if _, err := svc.CloseTaxPeriod(ctx, scope, lastMonth, financeopsmodels.TaxPeriodCloseInput{}); err == nil {
		t.Fatal("closing without a reason must be refused")
	}
	if _, err := svc.CloseTaxPeriod(ctx, scope, "2026-13", financeopsmodels.TaxPeriodCloseInput{Reason: "month end"}); err == nil {
		t.Fatal("an invalid key must be refused")
	}
	closed, err := svc.CloseTaxPeriod(ctx, scope, lastMonth, financeopsmodels.TaxPeriodCloseInput{Reason: "VAT return filed"})
	if err != nil || closed.Status != financeopsmodels.TaxPeriodClosed || closed.ClosedBy != scope.ActorID || closed.ClosedAt == nil {
		t.Fatalf("close = %+v %v", closed, err)
	}
	if _, err := svc.CloseTaxPeriod(ctx, scope, lastMonth, financeopsmodels.TaxPeriodCloseInput{Reason: "again"}); code(err) != financeopsusecases.ErrCodeTaxPeriodClosed {
		t.Fatalf("second close = %v", err)
	}
	var audits, announced int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_audit_records WHERE organization_id=$1 AND action='tax_period.closed' AND resource_id=$2 AND reason='VAT return filed'`, scope.OrganizationID, closed.ID).Scan(&audits)
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='tax_period.closed.v1'`, closed.ID).Scan(&announced)
	if audits != 1 || announced != 1 {
		t.Fatalf("audits=%d events=%d", audits, announced)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_tax_periods SET status='OPEN', closed_at=NULL WHERE id=$1`, closed.ID); err == nil {
		t.Fatal("a closed period must not reopen")
	}
	if _, err := pool.Exec(ctx, `DELETE FROM fleet_partner_tax_periods WHERE id=$1`, closed.ID); err == nil {
		t.Fatal("a closed period must not be deleted")
	}
	if listed, _ = svc.ListTaxPeriods(ctx, scope); len(listed["periods"].([]financeopsmodels.TaxPeriod)) != 1 {
		t.Fatalf("list = %v", listed)
	}

	// Void of A is refused (its revenue sits in the closed period), before
	// any approval is raised; a credit note dated now still posts.
	if _, err := svc.CancelInvoice(ctx, scope, a["id"].(string), financeopsmodels.InvoiceCancelInput{ExpectedVersion: v64(a, "version"), Reason: "duplicate"}); code(err) != financeopsusecases.ErrCodeTaxPeriodClosed {
		t.Fatalf("void into closed period = %v", err)
	}
	if _, err := svc.CancelInvoice(ctx, scope, a["id"].(string), financeopsmodels.InvoiceCancelInput{ExpectedVersion: v64(a, "version"), Reason: "duplicate", ApprovalRequestID: stubApprovalID}); code(err) != financeopsusecases.ErrCodeTaxPeriodClosed {
		t.Fatalf("approved void into closed period = %v", err)
	}
	if _, err := svc.CreditInvoice(ctx, scope, a["id"].(string), financeopsmodels.CreditNoteInput{ExpectedVersion: v64(a, "version"), AmountMinor: 5000, Reason: "full credit"}); err != nil {
		t.Fatalf("credit in the open period = %v", err)
	}

	// Retention: A is settled (CREDITED) and issued in a closed period, so it
	// does not hold the customer's records; B, credited but issued two
	// months ago in a period never closed, does.
	if blocker, err := retentionexec.OpenObligation(ctx, pool, scope.OrganizationID, "CUSTOMER", customer); err != nil || blocker != "" {
		t.Fatalf("closed-period settled invoice blocks retention: %q %v", blocker, err)
	}
	b := issue()
	if _, err := svc.CreditInvoice(ctx, scope, b["id"].(string), financeopsmodels.CreditNoteInput{ExpectedVersion: v64(b, "version"), AmountMinor: 5000, Reason: "full credit"}); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_invoices SET issued_at=$2 WHERE id=$1`, b["id"], olderStart.Add(48*time.Hour)); err != nil {
		t.Fatal(err)
	}
	if blocker, err := retentionexec.OpenObligation(ctx, pool, scope.OrganizationID, "CUSTOMER", customer); err != nil || blocker == "" {
		t.Fatalf("an invoice in an open older period must hold retention: %q %v", blocker, err)
	}

	// Defensive: if the running period were closed, nothing posts into it.
	currentStart, currentEnd, _ := financeopsmodels.TaxPeriodBounds(current, loc)
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_tax_periods(id,organization_id,period_key,starts_at,ends_at,status,closed_at,closed_by,close_reason) VALUES($1,$2,$3,$4,$5,'CLOSED',now(),'test','test')`,
		ids.New("txp"), scope.OrganizationID, current, currentStart, currentEnd); err != nil {
		t.Fatal(err)
	}
	c, err := svc.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN",
		DueDate: time.Now().UTC().AddDate(0, 0, 10), Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Run", Quantity: 1, UnitAmountMinor: 5000}}})
	if err != nil {
		t.Fatal(err)
	}
	c, _ = svc.SubmitInvoice(ctx, scope, c["id"].(string), v64(c, "version"))
	c, _ = svc.ApproveInvoice(ctx, approver, c["id"].(string), v64(c, "version"))
	if _, err := svc.IssueInvoice(ctx, approver, c["id"].(string), v64(c, "version")); code(err) != financeopsusecases.ErrCodeTaxPeriodClosed {
		t.Fatalf("issue into a closed period = %v", err)
	}
}
