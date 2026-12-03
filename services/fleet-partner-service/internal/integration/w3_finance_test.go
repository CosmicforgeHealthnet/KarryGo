package integration_test

import (
	"context"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/fleet-partner-service/internal/events"
	financeopsmodels "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/models"
	financeopsrepos "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/repositories"
	financeopsusecases "cosmicforge/logistics/services/fleet-partner-service/internal/features/financeops/usecases"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/ids"
	"cosmicforge/logistics/services/fleet-partner-service/internal/platform/tenant"
)

func w3FinanceService(pool *pgxpool.Pool) *financeopsusecases.Service {
	return financeopsusecases.NewService(financeopsusecases.Options{Store: financeopsrepos.NewRepository(pool),
		Events: events.NewDomainPublisher(events.NewOutboxRepository(pool)), Media: section2223Media{}, Wallet: &sectionPosting{},
		Flags: financeopsmodels.Flags{Invoices: true, Receivables: true, Expenses: true, Budgets: true, Compensation: true,
			Payroll: true, Settlements: true, Claims: true, Posting: true}})
}

func w3Approver(scope tenant.Context) tenant.Context {
	approver := scope
	approver.ActorID = ids.New("usr")
	approver.OrganizationUserID = approver.ActorID
	return approver
}

// TestW3ReceivableLedger covers spec 57.6 receivable_ledger_entries: the
// append-only subledger gets one entry per issue, credit note, payment and
// write-off, each carrying the running balance that equals the receivable's
// outstanding amount.
func TestW3ReceivableLedger(t *testing.T) {
	pool := testPool(t)
	scope, branch, customer := section2223Scope(t, pool)
	ctx := context.Background()
	svc := w3FinanceService(pool)
	approver := w3Approver(scope)
	invoice, err := svc.CreateInvoice(ctx, scope, financeopsmodels.InvoiceInput{BranchID: branch, CustomerID: customer, Currency: "NGN", DueDate: time.Now().UTC().AddDate(0, 0, 10), Lines: []financeopsmodels.InvoiceLineInput{{SourceType: "SHIPMENT", SourceReference: "w3-s-1", Description: "Haulage", Quantity: 1, UnitAmountMinor: 10000}}})
	if err != nil {
		t.Fatal(err)
	}
	id := invoice["id"].(string)
	if invoice, err = svc.SubmitInvoice(ctx, scope, id, v64(invoice, "version")); err != nil {
		t.Fatal(err)
	}
	if invoice, err = svc.ApproveInvoice(ctx, approver, id, v64(invoice, "version")); err != nil {
		t.Fatal(err)
	}
	if invoice, err = svc.IssueInvoice(ctx, approver, id, v64(invoice, "version")); err != nil {
		t.Fatal(err)
	}
	var receivableID string
	if err = pool.QueryRow(ctx, `SELECT id FROM fleet_partner_receivable_entries WHERE invoice_id=$1`, id).Scan(&receivableID); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.CreditInvoice(ctx, approver, id, financeopsmodels.CreditNoteInput{AmountMinor: 1000, Reason: "late delivery", ExpectedVersion: v64(invoice, "version")}); err != nil {
		t.Fatal(err)
	}
	payment := financeopsmodels.PaymentEvent{EventID: ids.New("evt"), OrganizationID: scope.OrganizationID, InvoiceID: id, PaymentReference: "pay-1", Currency: "NGN", AmountMinor: 4000, SourceVersion: 1}
	if err = svc.ApplyPayment(ctx, payment); err != nil {
		t.Fatal(err)
	}
	// A redelivered payment event adds nothing.
	if err = svc.ApplyPayment(ctx, payment); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.WriteOffReceivable(ctx, approver, receivableID, ""); appStatus(err) != 422 {
		t.Fatalf("write-off without reason = %v", err)
	}
	written, err := svc.WriteOffReceivable(ctx, approver, receivableID, "customer insolvent")
	if err != nil || written["status"] != "WRITTEN_OFF" {
		t.Fatalf("write-off = %v %v", written, err)
	}
	if _, err = svc.WriteOffReceivable(ctx, approver, receivableID, "again"); appStatus(err) != 409 {
		t.Fatalf("second write-off = %v", err)
	}
	ledger, err := svc.ReceivableLedger(ctx, scope, receivableID)
	if err != nil || len(ledger) != 4 {
		t.Fatalf("ledger = %v %v", ledger, err)
	}
	want := []struct {
		entry          string
		amount, balance float64
	}{{"INVOICE_ISSUED", 10000, 10000}, {"CREDIT_NOTE", 1000, 9000}, {"PAYMENT_RECEIVED", 4000, 5000}, {"WRITE_OFF", 5000, 0}}
	for i, w := range want {
		if ledger[i]["entryType"] != w.entry || ledger[i]["amountMinor"] != w.amount || ledger[i]["balanceAfterMinor"] != w.balance {
			t.Fatalf("ledger[%d] = %v, want %+v", i, ledger[i], w)
		}
	}
	if _, err = pool.Exec(ctx, `DELETE FROM fleet_partner_receivable_ledger_entries WHERE receivable_id=$1`, receivableID); err == nil {
		t.Fatal("subledger entries were deletable")
	}
}
