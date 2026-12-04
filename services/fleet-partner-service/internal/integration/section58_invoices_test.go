package integration_test

import (
	"context"
	"testing"
	"time"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	financeopsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/repositories"
	financeopsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
)

// TestSection58_InvoiceLifecycle covers 58.9: approval only from
// PENDING_APPROVAL, no self-approval, rejection and resubmission, the void
// of an issued invoice through an approval with a reversal credit note, the
// overdue sweep setting OVERDUE on the invoice, and the status history.
func TestSection58_InvoiceLifecycle(t *testing.T) {
	pool := testPool(t)
	scope, branch, customer := section2223Scope(t, pool)
	ctx := context.Background()
	svc := financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool), Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Media: section2223Media{}, Wallet: &sectionPosting{}, Approvals: stubApprovals{}, Flags: financeopsmodels.Flags{Invoices: true, Receivables: true, Workers: true}})
	approver := scope
	approver.ActorID, approver.OrganizationUserID = ids.New("usr"), "approver"
	create := func(due time.Time) map[string]any {
		inv, err := svc.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN", DueDate: due, Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: ids.New("shp"), Description: "Run", Quantity: 1, UnitAmountMinor: 5000}}})
		if err != nil {
			t.Fatal(err)
		}
		return inv
	}
	id := func(m map[string]any) string { return m["id"].(string) }

	inv := create(time.Now().UTC().AddDate(0, 0, 10))
	if _, err := svc.ApproveInvoice(ctx, approver, id(inv), v64(inv, "version")); err == nil {
		t.Fatal("approve from DRAFT must be refused")
	}
	inv, err := svc.SubmitInvoice(ctx, scope, id(inv), v64(inv, "version"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.ApproveInvoice(ctx, scope, id(inv), v64(inv, "version")); err == nil {
		t.Fatal("the submitter must not approve their own invoice")
	}
	if _, err := svc.RejectInvoice(ctx, approver, id(inv), v64(inv, "version"), ""); err == nil {
		t.Fatal("rejection needs a reason")
	}
	if inv, err = svc.RejectInvoice(ctx, approver, id(inv), v64(inv, "version"), "wrong rate"); err != nil || inv["status"] != "REJECTED" {
		t.Fatalf("reject = %v %v", inv["status"], err)
	}
	if inv, err = svc.SubmitInvoice(ctx, scope, id(inv), v64(inv, "version")); err != nil || inv["status"] != "PENDING_APPROVAL" {
		t.Fatalf("resubmit = %v %v", inv["status"], err)
	}
	if inv, err = svc.ApproveInvoice(ctx, approver, id(inv), v64(inv, "version")); err != nil {
		t.Fatal(err)
	}
	if inv, err = svc.IssueInvoice(ctx, approver, id(inv), v64(inv, "version")); err != nil {
		t.Fatal(err)
	}
	// Void: first call raises the approval, nothing changes.
	pending, err := svc.CancelInvoice(ctx, scope, id(inv), financeopsmodels.InvoiceCancelInput{ExpectedVersion: v64(inv, "version"), Reason: "duplicate billing"})
	if err != nil || pending["status"] != "ISSUED" || pending["approvalRequestId"] != stubApprovalID {
		t.Fatalf("void request = %v %v", pending, err)
	}
	if _, err := svc.CancelInvoice(ctx, scope, id(inv), financeopsmodels.InvoiceCancelInput{ExpectedVersion: v64(inv, "version"), Reason: "duplicate billing", ApprovalRequestID: "apr_not_approved"}); err == nil {
		t.Fatal("void with an unapproved request must be refused")
	}
	voided, err := svc.CancelInvoice(ctx, scope, id(inv), financeopsmodels.InvoiceCancelInput{ExpectedVersion: v64(inv, "version"), Reason: "duplicate billing", ApprovalRequestID: stubApprovalID})
	if err != nil || voided["status"] != "VOIDED" || voided["void_credit_note_id"] == nil {
		t.Fatalf("void = %v %v", voided, err)
	}
	var credit int64
	var receivable string
	if err := pool.QueryRow(ctx, `SELECT c.amount_minor,r.status FROM fleet_partner_credit_notes c JOIN fleet_partner_receivable_entries r ON r.invoice_id=c.invoice_id WHERE c.invoice_id=$1`, id(inv)).Scan(&credit, &receivable); err != nil || credit != 5000 || receivable != "REVERSED" {
		t.Fatalf("reversal credit=%d receivable=%s err=%v", credit, receivable, err)
	}
	history, err := svc.InvoiceStatusHistory(ctx, scope, id(inv))
	if err != nil || len(history) != 6 || history[5]["newStatus"] != "VOIDED" || history[5]["approvalReference"] != stubApprovalID {
		t.Fatalf("history = %v %v", history, err)
	}
	if _, err := pool.Exec(ctx, `UPDATE fleet_partner_invoice_status_history SET reason='x' WHERE invoice_id=$1`, id(inv)); err == nil {
		t.Fatal("invoice status history must be append-only")
	}

	// Overdue: an issued invoice past due becomes OVERDUE on the invoice.
	late := create(time.Now().UTC().AddDate(0, 0, -3))
	late, _ = svc.SubmitInvoice(ctx, scope, id(late), v64(late, "version"))
	late, _ = svc.ApproveInvoice(ctx, approver, id(late), v64(late, "version"))
	if late, err = svc.IssueInvoice(ctx, approver, id(late), v64(late, "version")); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.SweepOverdue(ctx, 50); err != nil {
		t.Fatal(err)
	}
	late, _ = svc.GetInvoice(ctx, scope, id(late))
	if late["status"] != "OVERDUE" {
		t.Fatalf("late invoice status = %v", late["status"])
	}
	var overdueEvents int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='invoice.overdue.v1'`, id(late)).Scan(&overdueEvents)
	if overdueEvents != 1 {
		t.Fatalf("invoice.overdue events = %d", overdueEvents)
	}
	// The daily per-organization pass (Section 62.10) uses the same
	// transition: OVERDUE on the invoice, a status-history row and one event.
	daily := create(time.Now().UTC().AddDate(0, 0, -2))
	daily, _ = svc.SubmitInvoice(ctx, scope, id(daily), v64(daily, "version"))
	daily, _ = svc.ApproveInvoice(ctx, approver, id(daily), v64(daily, "version"))
	if daily, err = svc.IssueInvoice(ctx, approver, id(daily), v64(daily, "version")); err != nil {
		t.Fatal(err)
	}
	if err := svc.RunOrganizationOverdue(ctx, scope.OrganizationID, time.Now().UTC(), "corr-daily"); err != nil {
		t.Fatal(err)
	}
	daily, _ = svc.GetInvoice(ctx, scope, id(daily))
	dailyHistory, _ := svc.InvoiceStatusHistory(ctx, scope, id(daily))
	if daily["status"] != "OVERDUE" || len(dailyHistory) == 0 || dailyHistory[len(dailyHistory)-1]["command"] != "overdue" {
		t.Fatalf("daily overdue: status=%v history=%v", daily["status"], dailyHistory)
	}
	if err := svc.RunOrganizationOverdue(ctx, scope.OrganizationID, time.Now().UTC(), "corr-daily-2"); err != nil {
		t.Fatal(err)
	}
	var dailyEvents int
	_ = pool.QueryRow(ctx, `SELECT count(*) FROM fleet_partner_outbox WHERE aggregate_id=$1 AND event_type='invoice.overdue.v1'`, id(daily)).Scan(&dailyEvents)
	if dailyEvents != 1 {
		t.Fatalf("a repeated daily pass must not re-announce: events=%d", dailyEvents)
	}
	// An overdue invoice can still be credited and voided.
	if _, err := svc.CancelInvoice(ctx, scope, id(late), financeopsmodels.InvoiceCancelInput{ExpectedVersion: v64(late, "version")}); err == nil {
		t.Fatal("void without a reason must be refused")
	}
	// Plain cancel of a not-yet-issued invoice needs no approval.
	draft := create(time.Now().UTC().AddDate(0, 0, 5))
	if cancelled, err := svc.CancelInvoice(ctx, scope, id(draft), financeopsmodels.InvoiceCancelInput{ExpectedVersion: v64(draft, "version")}); err != nil || cancelled["status"] != "CANCELLED" {
		t.Fatalf("cancel draft = %v %v", cancelled, err)
	}
}
