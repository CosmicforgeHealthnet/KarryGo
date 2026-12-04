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
		entry           string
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

// TestW3BudgetLinesAndCostAllocationSources covers spec 57.6 budget_lines
// (lines with a real cost centre reference, summing to the approved amount,
// projected from expenses) and cost allocations of work-order and payroll
// costs validated against the source total.
func TestW3BudgetLinesAndCostAllocationSources(t *testing.T) {
	pool := testPool(t)
	scope, branch, _ := section2223Scope(t, pool)
	ctx := context.Background()
	svc := w3FinanceService(pool)
	approver := w3Approver(scope)
	costCentre := ids.New("ccn")
	if _, err := pool.Exec(ctx, `INSERT INTO fleet_partner_cost_centres(id,organization_id,code,name) VALUES($1,$2,'FLEET-OPS','Fleet operations')`, costCentre, scope.OrganizationID); err != nil {
		t.Fatal(err)
	}
	start, end := time.Now().UTC().AddDate(0, 0, -1), time.Now().UTC().AddDate(0, 1, 0)
	// Lines must allocate exactly the approved amount.
	if _, err := svc.CreateBudget(ctx, scope, financeopsmodels.BudgetInput{CostCentre: "FLEET-OPS", Category: "FUEL", Currency: "NGN", PeriodStart: start, PeriodEnd: end, ApprovedAmountMinor: 9000,
		Lines: []financeopsmodels.BudgetLineInput{{CostCentre: "FLEET-OPS", Category: "FUEL", AllocatedAmountMinor: 5000}}}); appStatus(err) != 422 {
		t.Fatalf("lines not summing = %v", err)
	}
	budget, err := svc.CreateBudget(ctx, scope, financeopsmodels.BudgetInput{CostCentre: "FLEET-OPS", Category: "FUEL", Currency: "NGN", PeriodStart: start, PeriodEnd: end, ApprovedAmountMinor: 9000,
		Lines: []financeopsmodels.BudgetLineInput{{CostCentre: costCentre, Category: "FUEL", AllocatedAmountMinor: 6000, BranchID: branch}, {CostCentre: "LEGACY-CC", Category: "FUEL", AllocatedAmountMinor: 3000}}})
	if err != nil {
		t.Fatal(err)
	}
	lines, _ := budget["lines"].([]any)
	if len(lines) != 2 {
		t.Fatalf("budget lines = %v", budget["lines"])
	}
	var referenced, unreferenced int
	_ = pool.QueryRow(ctx, `SELECT count(*) FILTER (WHERE cost_centre_id=$2 AND cost_centre_code='FLEET-OPS'), count(*) FILTER (WHERE cost_centre_id IS NULL AND cost_centre_code='LEGACY-CC') FROM fleet_partner_budget_lines WHERE budget_id=$1`, budget["id"], costCentre).Scan(&referenced, &unreferenced)
	if referenced != 1 || unreferenced != 1 {
		t.Fatalf("line references = %d/%d", referenced, unreferenced)
	}
	if _, err = svc.BudgetCommand(ctx, approver, budget["id"].(string), "approve", v64(budget, "version")); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `INSERT INTO fleet_partner_expenses(id,organization_id,branch_id,category,cost_centre,currency,amount_minor,status,description,submitted_by) VALUES($1,$2,$3,'FUEL','FLEET-OPS','NGN',1500,'POSTED','diesel','u')`, ids.New("exp"), scope.OrganizationID, branch); err != nil {
		t.Fatal(err)
	}
	if err = financeopsrepos.NewRepository(pool).ProjectBudgets(ctx, scope.OrganizationID); err != nil {
		t.Fatal(err)
	}
	var actual int64
	_ = pool.QueryRow(ctx, `SELECT actual_minor FROM fleet_partner_budget_lines WHERE budget_id=$1 AND cost_centre_code='FLEET-OPS'`, budget["id"]).Scan(&actual)
	if actual != 1500 {
		t.Fatalf("line actual = %d, want 1500", actual)
	}

	// Work-order cost: the allocation must equal the asset cost recorded
	// against the completed work order.
	asset, workOrder := ids.New("ast"), ids.New("wor")
	if _, err = pool.Exec(ctx, `INSERT INTO fleet_partner_assets(id,organization_id,branch_id,asset_code,asset_type,ownership_type)VALUES($1,$2,$3,$4,'TRUCK','OWNED')`, asset, scope.OrganizationID, branch, "W3-"+asset[len(asset)-6:]); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `INSERT INTO fleet_partner_work_orders(id,organization_id,asset_id,source_type,source_reference,priority,required_work,status) VALUES($1,$2,$3,'MANUAL',$1,'LOW','Service','COMPLETED')`, workOrder, scope.OrganizationID, asset); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `INSERT INTO fleet_partner_asset_cost_entries(id,organization_id,asset_id,cost_type,source_type,source_reference,amount_minor,currency,incurred_at,recorded_by) VALUES($1,$2,$3,'MAINTENANCE','WORK_ORDER',$4,8000,'NGN',now(),'u')`, ids.New("ace"), scope.OrganizationID, asset, workOrder); err != nil {
		t.Fatal(err)
	}
	if _, err = svc.AllocateCost(ctx, scope, financeopsmodels.CostAllocationInput{SourceType: "WORK_ORDER", SourceID: workOrder, Method: "MANUAL", Reason: "split", Targets: []financeopsmodels.CostAllocationTarget{{TargetType: "BRANCH", TargetID: branch, AmountMinor: 7000}}}); appStatus(err) != 422 {
		t.Fatalf("work order allocation not matching its total = %v", err)
	}
	if _, err = svc.AllocateCost(ctx, scope, financeopsmodels.CostAllocationInput{SourceType: "WORK_ORDER", SourceID: workOrder, Method: "MANUAL", Reason: "split", Targets: []financeopsmodels.CostAllocationTarget{{TargetType: "BRANCH", TargetID: branch, AmountMinor: 5000}, {TargetType: "ASSET", TargetID: asset, AmountMinor: 3000}}}); err != nil {
		t.Fatal(err)
	}

	// Payroll cost: the net of the approved period's payroll entries.
	membership, period := ids.New("mem"), ids.New("pyp")
	if _, err = pool.Exec(ctx, `INSERT INTO fleet_partner_organization_provider_memberships(id,organization_id,provider_service,service_category,provider_id,onboarding_source,status)VALUES($1,$2,'driver-dispatch-delivery-service','DISPATCH',$3,'EXISTING_PROVIDER_LINKED','ACTIVE')`, membership, scope.OrganizationID, ids.New("pro")); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `INSERT INTO fleet_partner_payroll_periods(id,organization_id,branch_id,period_start,period_end,currency,status,calculation_version,created_by) VALUES($1,$2,$3,current_date-7,current_date,'NGN','APPROVED',1,'u')`, period, scope.OrganizationID, branch); err != nil {
		t.Fatal(err)
	}
	if _, err = pool.Exec(ctx, `INSERT INTO fleet_partner_payroll_entries(id,organization_id,payroll_period_id,membership_id,currency,calculation_version,gross_minor,deduction_minor,net_minor,status) VALUES($1,$2,$3,$4,'NGN',1,4000,0,4000,'APPROVED')`, ids.New("pye"), scope.OrganizationID, period, membership); err != nil {
		t.Fatal(err)
	}
	set, err := svc.AllocateCost(ctx, scope, financeopsmodels.CostAllocationInput{SourceType: "PAYROLL", SourceID: period, Method: "EVEN", Reason: "payroll split", Targets: []financeopsmodels.CostAllocationTarget{{TargetType: "BRANCH", TargetID: branch}, {TargetType: "PROVIDER", TargetID: membership}}})
	if err != nil {
		t.Fatal(err)
	}
	var allocated int64
	_ = pool.QueryRow(ctx, `SELECT sum(amount_minor) FROM fleet_partner_cost_allocations WHERE allocation_set_id=$1 AND source_type='PAYROLL'`, set["allocationSetId"]).Scan(&allocated)
	if allocated != 4000 {
		t.Fatalf("payroll allocated = %d", allocated)
	}
	if _, err = svc.AllocateCost(ctx, scope, financeopsmodels.CostAllocationInput{SourceType: "PAYROLL", SourceID: period, Method: "EVEN", Reason: "again", Targets: []financeopsmodels.CostAllocationTarget{{TargetType: "BRANCH", TargetID: branch}}}); appStatus(err) != 409 {
		t.Fatalf("second payroll allocation = %v", err)
	}
}
